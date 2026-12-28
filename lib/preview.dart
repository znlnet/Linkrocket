// Only the preview entry point uses sample state. The native route uses HomePage.
import 'dart:async';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:hiddify/features/linkrocket/dashboard.dart';
import 'package:hiddify/features/linkrocket/nodes.dart';
import 'package:hiddify/features/linkrocket/qr.dart';

void main() => runApp(const Demo());

class Demo extends StatefulWidget {
  const Demo({super.key});
  @override
  State<Demo> createState() => _DemoState();
}

class _DemoState extends State<Demo> {
  final nodes = <RocketNode>[
    const RocketNode('a', '日本 · 东京 01', '个人订阅', 'VLESS', ms: 42),
    const RocketNode('a', '香港 · 香港 01', '个人订阅', 'VLESS', ms: 28),
    const RocketNode('a', '新加坡 01', '个人订阅', 'VLESS', ms: 68),
    const RocketNode('b', '美国 · 洛杉矶 01', '', 'VLESS', ms: 156),
    const RocketNode('a', '英国 · 伦敦 01', '个人订阅', 'VLESS', ms: 192),
    const RocketNode('c', '德国 · 法兰克福 01', '', 'VLESS', ms: 208),
  ];
  late RocketNode? selected = nodes.first;
  final stars = <String>{};
  ThemeMode mode = ThemeMode.light;
  bool smart = true;
  Phase phase = Phase.connected;
  DateTime? when = DateTime.now().subtract(const Duration(hours: 1, minutes: 26, seconds: 8));
  int down = 13421773;
  int up = 1258291;
  int serial = 0;
  int attempt = 0;
  final random = Random(807);
  late final Timer timer;
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(milliseconds: 1800), (_) {
      if (phase == Phase.connected) {
        setState(() {
          down = 4800000 + random.nextInt(10300000);
          up = 300000 + random.nextInt(1680000);
        });
      }
    });
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  void stop() {
    attempt++;
    phase = Phase.idle;
    when = null;
    down = 0;
    up = 0;
  }

  Future<void> toggle() async {
    final start = phase == Phase.idle;
    final token = ++attempt;
    setState(() {
      phase = start ? Phase.starting : Phase.stopping;
    });
    await Future<void>.delayed(Duration(milliseconds: start ? 1050 : 400));
    if (!mounted || attempt != token) return;
    setState(() {
      if (start) {
        phase = Phase.connected;
        when = DateTime.now();
      } else {
        stop();
      }
    });
  }

  void ping([String? id]) {
    setState(() {
      for (int i = 0; i < nodes.length; i++) {
        final n = nodes[i];
        if (id != null && id != n.profile) continue;
        nodes[i] = RocketNode(
          n.profile,
          n.tag,
          n.source,
          n.protocol,
          ms: ((n.ms == 0 ? 65 : n.ms) + random.nextInt(24) - 10).clamp(10, 600),
        );
        if (n.id == selected?.id) selected = nodes[i];
      }
    });
  }

  Future<bool> add(RocketImport data) async {
    final profile = 'added${++serial}';
    final source = data.name.isEmpty ? '新订阅 $serial' : data.name;
    final added = data.remote
        ? [
            RocketNode(profile, '示例 · 日本 $serial', source, 'VLESS'),
            RocketNode(profile, '示例 · 香港 $serial', source, 'VLESS'),
          ]
        : data.text.split('\n').asMap().entries.map((e) {
            final u = Uri.parse(e.value);
            final label = u.fragment.isEmpty ? 'VLESS ${e.key + 1}' : Uri.decodeComponent(u.fragment);
            return RocketNode(profile, label, '', 'VLESS');
          }).toList();
    setState(() {
      nodes.insertAll(0, added);
      selected = added.first;
    });
    return true;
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
      debugShowCheckedModeBanner: false,
      title: 'Linkrocket · 交互预览',
      themeMode: mode,
      theme: style(Brightness.light),
      darkTheme: style(Brightness.dark),
      home: RocketView(
        demo: true,
        phase: phase,
        nodes: nodes,
        selected: selected,
        stars: stars,
        when: when,
        down: down,
        up: up,
        smart: smart,
        theme: mode,
        sources: [
          for (final id in nodes.map((n) => n.profile).toSet())
            (
              id: id,
              name: nodes.firstWhere((n) => n.profile == id).remote
                  ? nodes.firstWhere((n) => n.profile == id).source
                  : nodes.firstWhere((n) => n.profile == id).name,
              remote: nodes.firstWhere((n) => n.profile == id).remote,
              count: nodes.where((n) => n.profile == id).length,
            ),
        ],
        toggle: toggle,
        choose: (n) => setState(() => selected = n),
        favorite: (n) => setState(() {
          if (!stars.add(n.id)) stars.remove(n.id);
        }),
        setSmart: (b) => setState(() => smart = b),
        setTheme: (m) => setState(() => mode = m),
        ping: () async => ping(),
        add: add,
        refresh: ping,
        remove: (id) => setState(() {
          nodes.removeWhere((n) => n.profile == id);
          if (selected?.profile == id) {
            stop();
            selected = nodes.firstOrNull;
          }
        }),
        scan: () async {
          final file = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
          if (file == null) return null;
          return decodeQrFile(file.files.single.bytes!);
        },
      ),
    );
  }
}
