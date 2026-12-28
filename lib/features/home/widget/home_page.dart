// Linkrocket, a modified Hiddify client. See LICENSE.md for the full terms.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/core/router/dialog/dialog_notifier.dart';
import 'package:hiddify/core/theme/app_theme_mode.dart';
import 'package:hiddify/core/theme/theme_preferences.dart';
import 'package:hiddify/features/connection/model/connection_status.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/linkrocket/dashboard.dart';
import 'package:hiddify/features/linkrocket/mobile_network.dart';
import 'package:hiddify/features/linkrocket/nodes.dart';
import 'package:hiddify/features/linkrocket/qr.dart';
import 'package:hiddify/features/linkrocket/tcp_latency.dart';
import 'package:hiddify/features/profile/data/profile_data_providers.dart';
import 'package:hiddify/features/profile/model/profile_entity.dart';
import 'package:hiddify/features/profile/notifier/active_profile_notifier.dart';
import 'package:hiddify/features/profile/notifier/profile_notifier.dart';
import 'package:hiddify/features/profile/overview/profiles_notifier.dart';
import 'package:hiddify/features/proxy/active/active_proxy_notifier.dart';
import 'package:hiddify/features/proxy/overview/proxies_overview_notifier.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/features/stats/notifier/stats_notifier.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

/// Key this cache by profile revision, not connection ticks. Read the same
/// normalized files as Hiddify's editor. No raw configuration in preferences.
final _offlineNodes = FutureProvider.autoDispose.family<List<RocketNode>, ProfileEntity>((ref, profile) async {
  final repo = await ref.watch(profileRepositoryProvider.future);
  final source = profile is RemoteProfileEntity ? profile.name : '';
  final id = profile.id;
  final raw = (await repo.getRawConfig(id).run()).getOrElse((_) => '');
  var list = await _parse(id, source, raw);
  if (list.isEmpty) {
    final built = (await repo.generateConfig(id).run()).getOrElse((_) => '');
    list = await _parse(id, source, built);
  }
  return list.isEmpty ? [RocketNode(id, profile.name, source, '', isFallback: true)] : list;
});
Future<List<RocketNode>> _parse(String id, String source, String raw) =>
    Isolate.run(() => indexProfile(id, source, raw));

Future<Map<String, TcpTarget>> _targets(String raw, Set<String> tags) => Isolate.run(() => tcpTargets(raw, tags));

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});
  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  static const starKey = 'linkrocket.starred.v1';
  final stars = <String>{};
  DateTime? start;
  RocketNode? pending;
  Timer? timeout;
  bool switching = false;
  bool sent = false;
  ProfileEntity? measured;
  Map<String, int> delays = {};
  int revision = 0;

  Future<void> ping(ProfileEntity? profile, Iterable<RocketNode> nodes) async {
    if (profile == null) {
      toast('请先选择节点来源');
      return;
    }
    final token = ++revision;
    final tags = nodes.map((n) => n.tag).toSet();
    final repo = await ref.read(profileRepositoryProvider.future);
    final raw = (await repo.getRawConfig(profile.id).run()).getOrElse((_) => '');
    var targets = await _targets(raw, tags);
    if (targets.isEmpty) {
      final built = (await repo.generateConfig(profile.id).run()).getOrElse((_) => '');
      targets = await _targets(built, tags);
    }
    if (!mounted || token != revision || ref.read(activeProfileProvider).valueOrNull != profile) return;
    if (targets.isEmpty) {
      toast('当前来源没有可直接测量的 TCP 节点');
      return;
    }
    final results = await probeTcp(targets);
    if (!mounted || token != revision || ref.read(activeProfileProvider).valueOrNull != profile) return;
    setState(() {
      measured = profile;
      delays = results;
    });
    if (results.values.every((v) => v == 0)) toast('无法取得直连网络，未经过代理测速');
  }

  @override
  void initState() {
    super.initState();
    stars.addAll(ref.read(sharedPreferencesProvider).requireValue.getStringList(starKey) ?? []);
  }

  @override
  void dispose() {
    timeout?.cancel();
    super.dispose();
  }

  void toast(String s) {
    if (mounted) notice(context, s);
  }

  void pin(RocketNode n) {
    setState(() {
      if (!stars.add(n.id)) stars.remove(n.id);
    });
    ref.read(sharedPreferencesProvider).requireValue.setStringList(starKey, stars.toList());
  }

  Future<String?> scan() async {
    if (Platform.isAndroid || Platform.isIOS) return ref.read(dialogNotifierProvider.notifier).showQrScanner();
    final image = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
    final bytes = image?.files.single.bytes;
    if (bytes == null) return null;
    return Isolate.run(() => decodeQrFile(bytes));
  }

  Future<bool> add(RocketImport data) async {
    if (switching || ref.read(addProfileNotifierProvider).isLoading) return false;
    if (ref.read(activeProfileProvider).valueOrNull != null && ref.read(serviceRunningProvider)) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('切换配置？'),
          content: const Text('导入后将激活新配置，当前连接可能短暂中断。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('继续')),
          ],
        ),
      );
      if (!mounted || ok != true) return false;
    }
    final notifier = ref.read(addProfileNotifierProvider.notifier);
    if (data.remote) {
      await notifier.addManual(
        url: data.text,
        userOverride: UserOverride(
          name: data.name.isEmpty ? null : data.name,
          updateInterval: data.interval > 0 ? data.interval : null,
          isAutoUpdateDisable: data.interval == 0,
        ),
      );
    } else {
      await notifier.addClipboard(data.text);
    }
    if (!mounted) return false;
    final saved = ref.read(addProfileNotifierProvider).valueOrNull != null;
    if (saved) clearPick();
    return saved;
  }

  Future<Map<String, dynamic>> network(Map<String, dynamic> request) async {
    final op = request['op'];
    if (op == 'address') {
      final source = ref
          .read(profilesNotifierProvider)
          .valueOrNull
          ?.whereType<RemoteProfileEntity>()
          .where((p) => p.id == request['id'])
          .firstOrNull;
      if (source == null) throw const FormatException('找不到订阅');
      return {'address': source.url};
    }
    if (op == 'policy') {
      final next = await MobileRouting.load(request['policy'] as Map<String, dynamic>);
      if (!mounted) throw const FormatException('请返回首页重试');
      final ok = await ref.read(sharedPreferencesProvider).requireValue.setString(routingKey, jsonEncode(next.policy));
      if (!ok || !mounted) throw const FormatException('未能保存策略');
      ref.read(mobileRouting.notifier).state = next;
    }
    if (op == 'clear') MobileVisits.entries.clear();
    if (op == 'record') {
      final on = request['value'] == true;
      ref.read(mobileRecording.notifier).state = on;
      if (!on) MobileVisits.entries.clear();
    }
    final current = ref.read(mobileRouting);
    if (current == null) throw const FormatException('缺少本地分流文件，请使用完整安装包');
    return {
      'policy': current.policy,
      'visits': List.of(MobileVisits.entries),
      'recording': ref.read(mobileRecording),
      'smart': ref.read(ConfigOptions.rocketSmart),
      'running': ref.read(serviceRunningProvider),
      'preset': {'choices': current.choices, 'groups': current.groups, 'enhancedAvailable': true},
    };
  }

  void clearPick() {
    timeout?.cancel();
    pending = null;
    sent = false;
  }

  void expirePick() {
    timeout?.cancel();
    timeout = Timer(const Duration(seconds: 15), () {
      if (!mounted || pending == null) return;
      setState(clearPick);
      toast('核心未确认所选节点，请检查当前连接');
    });
  }

  Future<void> waitUntil(bool Function() ready) async {
    final until = DateTime.now().add(const Duration(seconds: 15));
    while (mounted && !ready()) {
      if (DateTime.now().isAfter(until)) throw TimeoutException('状态未更新');
      await Future<void>.delayed(const Duration(milliseconds: 75));
    }
  }

  Future<void> choose(RocketNode n) async {
    if (switching || ref.read(connectionNotifierProvider).valueOrNull?.isSwitching == true) {
      toast('正在切换，请稍候');
      return;
    }
    final cross = ref.read(activeProfileProvider).valueOrNull?.id != n.profile;
    final live = ref.read(serviceRunningProvider);
    final ctrl = ref.read(connectionNotifierProvider.notifier);
    setState(() {
      switching = true;
      clearPick();
    });
    try {
      // Avoid issuing a pick against the previous subscription when two
      // subscriptions use identical tags. Wait for the native stop event.
      if (cross && live) {
        await ctrl.toggleConnection();
        await waitUntil(() => ref.read(connectionNotifierProvider).valueOrNull is Disconnected);
        if (!mounted) return;
      }
      if (cross) {
        await ref.read(profilesNotifierProvider.notifier).selectActiveProfile(n.profile);
        await waitUntil(() => ref.read(activeProfileProvider).valueOrNull?.id == n.profile);
        if (!mounted) return;
        ref.invalidate(proxiesOverviewNotifierProvider);
      }
      if (!n.isFallback) pending = n;
      if (live) expirePick();
      if (cross && live) await ctrl.toggleConnection();
    } catch (_) {
      clearPick();
      toast('无法切换配置，请检查节点和连接状态');
    } finally {
      if (mounted) setState(() => switching = false);
    }
  }

  Future<void> applyPick() async {
    final node = pending;
    if (!mounted || node == null || sent || switching || !ref.read(serviceRunningProvider)) return;
    final group = ref.read(proxiesOverviewNotifierProvider).valueOrNull;
    if (group == null || ref.read(activeProfileProvider).valueOrNull?.id != node.profile) return;
    if (!group.items.any((o) => o.tag == node.tag && !o.isGroup)) return;
    sent = true;
    try {
      if (group.selected != node.tag) {
        await ref.read(proxiesOverviewNotifierProvider.notifier).changeProxy(group.tag, node.tag);
      }
      if (mounted && identical(pending, node)) {
        if (ref.read(proxiesOverviewNotifierProvider).valueOrNull?.selected != node.tag) toast('切换未成功，仍显示实际连接');
        setState(clearPick);
      }
    } catch (_) {
      if (mounted && identical(pending, node)) {
        setState(clearPick);
        toast('切换失败');
      }
    }
  }

  Future<void> toggle() async {
    if (switching) return;
    final before = ref.read(connectionNotifierProvider).valueOrNull;
    if (before == null && !ref.read(connectionNotifierProvider).hasError) {
      toast('正在初始化连接服务');
      return;
    }
    if (before is Disconnected && pending != null) sent = false;
    await ref.read(connectionNotifierProvider.notifier).toggleConnection();
  }

  Future<void> refresh(ProfileEntity profile) async {
    if (profile is! RemoteProfileEntity) return;
    final p = updateProfileNotifierProvider(profile.id);
    await ref.read(p.notifier).updateProfile(profile);
    if (mounted && !ref.read(p).hasError) {
      revision++;
      if (measured?.id == profile.id) measured = null;
      ref.invalidate(_offlineNodes(profile));
      toast('订阅已更新');
    }
  }

  Future<void> remove(ProfileEntity profile) async {
    try {
      await ref.read(profilesNotifierProvider.notifier).deleteProfile(profile);
      if (!mounted) return;
      if (pending?.profile == profile.id) clearPick();
      stars.removeWhere((k) => k.startsWith('["${profile.id}",'));
      await ref.read(sharedPreferencesProvider).requireValue.setStringList(starKey, stars.toList());
    } catch (_) {
      toast('移除失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(profilesNotifierProvider);
    final profiles = data.valueOrNull ?? <ProfileEntity>[];
    final active = ref.watch(activeProfileProvider).valueOrNull;
    final conn = ref.watch(connectionNotifierProvider);
    final status = conn.valueOrNull;
    final running = status?.isRunning ?? false;
    final group = ref.watch(proxiesOverviewNotifierProvider).valueOrNull;
    final live = ref.watch(activeProxyNotifierProvider).valueOrNull;
    final stats = ref.watch(statsNotifierProvider).valueOrNull;
    final busy = ref.watch(addProfileNotifierProvider).isLoading;
    ref.listen(connectionNotifierProvider, (prev, next) {
      if (next.valueOrNull is Disconnected) {
        timeout?.cancel();
        sent = false;
      }
      if (next.valueOrNull?.isRunning == true && prev?.valueOrNull?.isRunning != true && pending != null) expirePick();
    });
    if (status is Connected) start ??= DateTime.now();
    if (!running) start = null;
    final phase = switch (status) {
      Connected() => Phase.connected,
      Waiting() => Phase.waiting,
      NoAvailableProxies() => Phase.unreachable,
      HotReloading() => Phase.reloading,
      Connecting() => Phase.starting,
      Disconnecting() => Phase.stopping,
      Disconnected(connectionFailure: final _?) => Phase.failed,
      _ => conn.hasError ? Phase.failed : Phase.idle,
    };
    final nodes = <RocketNode>[];
    final sources = <SourceInfo>[];
    var loading = data.isLoading;
    for (final p in profiles) {
      final offline = ref.watch(_offlineNodes(p));
      loading = loading || offline.isLoading;
      final rows = <String, RocketNode>{for (final n in offline.valueOrNull ?? <RocketNode>[]) n.tag: n};
      if (p.id == active?.id && running && group != null) {
        if (group.items.any((o) => !o.isGroup)) rows.removeWhere((_, n) => n.isFallback);
        for (final o in group.items) {
          if (o.isGroup || o.tag.isEmpty || o.tag.contains('://') || ['direct', 'dns', 'block'].contains(o.type)) {
            continue;
          }
          rows[o.tag] = RocketNode(
            p.id,
            o.tag,
            p is RemoteProfileEntity ? p.name : '',
            o.type,
            flag: o.ipinfo.countryCode,
          );
        }
      }
      for (final n in rows.values) {
        final ms = measured == p ? delays[n.tag] : null;
        nodes.add(
          ms == null
              ? n
              : RocketNode(n.profile, n.tag, n.source, n.protocol, ms: ms, flag: n.flag, isFallback: n.isFallback),
        );
      }
      sources.add((id: p.id, name: p.name, remote: p is RemoteProfileEntity, count: rows.length));
    }
    final current = nodes.where((n) => n.profile == active?.id);
    final desired = pending?.profile == active?.id ? pending : null;
    if (desired != null && running && !sent && !switching && group != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) applyPick();
      });
    }
    final node = running
        ? current.where((n) => n.tag == group?.selected).firstOrNull ??
              current.where((n) => n.tag == live?.tag).firstOrNull
        : current.where((n) => n.tag == desired?.tag).firstOrNull ?? (current.length == 1 ? current.firstOrNull : null);
    final display =
        node ?? (active == null ? null : RocketNode(active.id, '${active.name} · 自动选择', '', '', isFallback: true));
    final routing = ref.watch(mobileRouting);
    final preset = routing?.policy['preset'] as String?;
    return RocketView(
      routing: routing == null || preset == null
          ? null
          : (
              preset: preset,
              title: (routing.choices[preset] as Map)['title'] as String,
              enhanced: routing.policy['enhanced'] == true,
              customCount: (routing.policy['rules'] as List).length,
            ),
      phase: phase,
      nodes: nodes,
      sources: sources,
      selected: display,
      stars: stars,
      when: start,
      down: stats?.downlink.toInt() ?? 0,
      up: stats?.uplink.toInt() ?? 0,
      smart: ref.watch(ConfigOptions.rocketSmart),
      theme: ref.watch(themePreferencesProvider).flutterThemeMode,
      setSmart: (val) => ref.read(ConfigOptions.rocketSmart.notifier).update(val),
      setTheme: (val) =>
          ref.read(themePreferencesProvider.notifier).changeThemeMode(AppThemeMode.values.byName(val.name)),
      scan: scan,
      add: add,
      choose: choose,
      toggle: toggle,
      favorite: pin,
      loading: loading,
      busy: switching || busy || sent,
      ping: () => ping(active, current),
      refresh: (id) => refresh(profiles.firstWhere((p) => p.id == id)),
      remove: (id) => remove(profiles.firstWhere((p) => p.id == id)),
      network: Platform.isAndroid || Platform.isIOS ? network : null,
      mobileCamera: Platform.isAndroid || Platform.isIOS,
      advanced: () => context.go('/settings'),
    );
  }
}
