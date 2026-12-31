// Desktop portable shell. The OS build and the offline demo use separate entries.
import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:hiddify/features/linkrocket/dashboard.dart';
import 'package:hiddify/features/linkrocket/nodes.dart';
import 'package:hiddify/features/linkrocket/qr.dart';
import 'package:http/http.dart' as http;

@JS('webkit.messageHandlers.linkrocketSidebar.postMessage')
external JSPromise<JSString> _sidebar(JSString intent);

Future<bool> _resizeMac(bool compact) async {
  final reply = await _sidebar((compact ? 'compact' : 'expand').toJS).toDart;
  return reply.toDart == 'resized';
}

@JS('rocketSession')
external String get _token;

void main() => runApp(const Portable());

class Portable extends StatefulWidget {
  const Portable({super.key});
  @override
  State<Portable> createState() => _PortableState();
}

class _PortableState extends State<Portable> {
  final messenger = GlobalKey<ScaffoldMessengerState>();
  List<RocketNode> nodes = [];
  List<SourceInfo> sources = [];
  Set<String> stars = {};
  RocketNode? selected;
  ThemeMode theme = ThemeMode.system;
  String systemProxy = '';
  ({bool tcp, bool udp})? proxyProtocols;
  String? clientVersion;
  RoutingSummary? routing;
  bool smart = true;
  bool busy = false;
  bool polling = false;
  bool loading = true;
  Phase phase = Phase.idle;
  DateTime? since;
  int down = 0;
  int up = 0;
  int? lastDown;
  int? lastUp;
  DateTime? lastTime;
  int serial = 0;
  int failures = 0;
  String? importError;
  Timer? timer;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      call('state');
    });
    timer = Timer.periodic(const Duration(milliseconds: 1400), (_) {
      if (!busy && !polling) call('state');
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  void say(String message) {
    messenger.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), behavior: SnackBarBehavior.floating));
  }

  void apply(Map<String, dynamic> s) {
    final items = <RocketNode>[];
    final origins = <SourceInfo>[];
    final pins = <String>{};
    RocketNode? current;
    for (final p in (s['profiles'] as List).cast<Map<String, dynamic>>()) {
      final rows = (p['nodes'] as List).cast<Map<String, dynamic>>();
      origins.add((id: p['id'] as String, name: p['title'] as String, remote: p['remote'] as bool, count: rows.length));
      for (final r in rows) {
        final n = RocketNode(
          p['id'] as String,
          r['tag'] as String,
          p['remote'] == true ? p['title'] as String : '',
          r['protocol'] as String? ?? 'VLESS',
          ms: r['ms'] as int,
        );
        if (r['star'] == true) pins.add(n.id);
        if (s['source'] == n.profile && s['tag'] == n.tag) current = n;
        items.add(n);
      }
    }
    selected = current;
    sources = origins;
    nodes = items;
    stars = pins;
    clientVersion = s['macVersion'] as String?;
    systemProxy = s['systemProxy'] as String? ?? '';
    proxyProtocols = (tcp: s['tcpProxy'] != false, udp: s['udpProxy'] == true);
    smart = s['smart'] as bool;
    routing = (
      preset: s['routingPreset'] as String,
      title: s['routingTitle'] as String,
      enhanced: s['enhanced'] == true,
      customCount: s['customCount'] as int,
    );
    theme = ThemeMode.values.byName(s['theme'] as String);
    phase = s['running'] == true ? Phase.connected : Phase.idle;
    final next = s['since'] == null ? null : DateTime.fromMillisecondsSinceEpoch(s['since'] as int);
    final now = DateTime.now();
    final dt = lastTime == null ? 0 : now.difference(lastTime!).inMilliseconds;
    final rx = (s['download'] as int?) ?? 0;
    final tx = (s['upload'] as int?) ?? 0;
    if (next != null && since == next && dt > 0) {
      down = ((rx - (lastDown ?? 0)) * 1000 ~/ dt).clamp(0, 1125899906842624);
      up = ((tx - (lastUp ?? 0)) * 1000 ~/ dt).clamp(0, 1125899906842624);
    } else {
      down = 0;
      up = 0;
    }
    lastDown = rx;
    lastUp = tx;
    lastTime = now;
    since = next;
  }

  Future<Map<String, dynamic>> network(Map<String, dynamic> request) async {
    final response = await http
        .post(
          Uri.base.resolve('/rpc'),
          headers: {'Authorization': 'Bearer $_token', 'Content-Type': 'application/json'},
          body: jsonEncode(request),
        )
        .timeout(const Duration(seconds: 45));
    if (response.statusCode != 200) throw const FormatException();
    final state = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    if (mounted && (request['op'] == 'setTCP' || request['op'] == 'setUDP')) {
      setState(() => apply(state));
    }
    if (state['error'] != null) throw FormatException(state['error'] as String);
    if ((request['op'] == 'policy' || request['op'] == 'setApplications') && mounted) unawaited(call('state'));
    return state;
  }

  Future<bool> call(String op, [Map<String, dynamic> extra = const {}]) async {
    if (busy || !mounted) return false;
    final read = op == 'state';
    if (op == 'add') importError = null;
    final token = ++serial;
    if (read) {
      polling = true;
    } else {
      setState(() {
        busy = true;
        if (op == 'start') phase = Phase.starting;
        if (op == 'stop') phase = Phase.stopping;
        if ((op == 'select' || op == 'smart') && since != null) phase = Phase.reloading;
      });
    }
    try {
      final r = await http
          .post(
            Uri.base.resolve('/rpc'),
            headers: {'Authorization': 'Bearer $_token', 'Content-Type': 'application/json'},
            body: jsonEncode({'op': op, ...extra}),
          )
          .timeout(const Duration(seconds: 50));
      if (!mounted || serial != token) return false;
      if (r.statusCode != 200) throw const FormatException();
      final state = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      setState(() {
        apply(state);
        loading = false;
        failures = 0;
      });
      if (state['error'] != null) {
        if (op == 'add') {
          importError = state['error'] as String;
        } else {
          say(state['error'] as String);
        }
        return false;
      }
      if (state['notice'] != null) say(state['notice'] as String);
      if (op == 'refresh') say('订阅已更新');
      if (op == 'add' && sources.isNotEmpty) say('已导入 ${sources.first.count} 个节点');
      return true;
    } catch (_) {
      if (!mounted || serial != token) return false;
      if (!read || ++failures == 2) {
        setState(() {
          phase = Phase.failed;
          loading = false;
          since = null;
          up = down = 0;
        });
        if (op == 'add') {
          importError = '本机服务未响应，请检查节点列表后重试';
        } else {
          say('无法联系本机服务，请重新打开 Linkrocket');
        }
      }
      return false;
    } finally {
      if (read) {
        polling = false;
      } else if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ThemeData style(Brightness b) => ThemeData(
      brightness: b,
      useMaterial3: true,
      fontFamily: 'Roboto',
      fontFamilyFallback: const ['RocketCN'],
      colorSchemeSeed: violet,
    );
    return MaterialApp(
      title: 'Linkrocket',
      debugShowCheckedModeBanner: false,
      theme: style(Brightness.light),
      darkTheme: style(Brightness.dark),
      themeMode: theme,
      scaffoldMessengerKey: messenger,
      home: RocketView(
        nodes: nodes,
        sources: sources,
        stars: stars,
        selected: selected,
        phase: phase,
        down: down,
        up: up,
        smart: smart,
        when: since,
        theme: theme,
        busy: busy,
        loading: loading,
        setSmart: (v) => call('smart', {'value': v}),
        setTheme: (v) => call('theme', {'text': v.name}),
        favorite: (n) => call('favorite', {'id': n.profile, 'tag': n.tag}),
        choose: (n) => call('select', {'id': n.profile, 'tag': n.tag}),
        toggle: () => call(phase == Phase.connected ? 'stop' : 'start'),
        ping: () async {
          try {
            await network({'op': 'ping'});
            if (mounted) await call('state');
          } on FormatException catch (e) {
            if (mounted) say(e.message.isEmpty ? '测速未完成，请稍后重试' : e.message);
          }
        },
        refresh: (id) => call('refresh', {'id': id}),
        remove: (id) => call('remove', {'id': id}),
        network: network,
        routing: routing,
        systemProxy: systemProxy,
        proxyProtocols: proxyProtocols,
        clientVersion: clientVersion,
        resizeWindow: clientVersion == null ? null : _resizeMac,
        checkUpdate: clientVersion == null ? null : () => call('checkUpdate'),
        proxyWindow: () => call('browser'),
        add: (data) async {
          final ok = await call('add', {'text': data.text, 'name': data.name, 'hours': data.interval});
          if (!ok && importError != null) throw FormatException(importError!);
          return ok;
        },
        scan: () async {
          final result = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
          final bytes = result?.files.single.bytes;
          if (bytes == null) return null;
          return decodeQrFile(bytes);
        },
      ),
    );
  }
}
