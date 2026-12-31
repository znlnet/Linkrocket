import 'dart:async';
import 'dart:math' as math;

import 'package:circle_flags/circle_flags.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hiddify/features/linkrocket/emoji_native.dart'
    if (dart.library.js_interop) 'package:hiddify/features/linkrocket/emoji_web.dart';
import 'package:hiddify/features/linkrocket/nodes.dart';

part 'applications.dart';
part 'forms.dart';
part 'network_panel.dart';
part 'preset_picker.dart';
part 'rule_summary.dart';
part 'visuals.dart';

const violet = Color(0xff6042fa);
const iris = Color(0xffa08aff);
const lightBg = Color(0xfffafbff);
const darkBg = Color(0xff0e0f1c);
const brandGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xff8055ff), Color(0xff4928f9)],
);
bool night(BuildContext c) => Theme.of(c).brightness == Brightness.dark;
Color ink(BuildContext c) => night(c) ? const Color(0xfff2f2ff) : const Color(0xff151626);
Color hint(BuildContext c) => night(c) ? const Color(0xffb2b5cd) : const Color(0xff686d83);
Color accent(BuildContext c) => night(c) ? iris : violet;
Color line(BuildContext c) => night(c) ? const Color(0xff282b40) : const Color(0xffe5e6f0);
Color tint(BuildContext c) => night(c) ? const Color(0xff1d2032) : const Color(0xffedeff7);
Color paper(BuildContext c) => night(c) ? const Color(0xff171927) : Colors.white;
Color ok(BuildContext c) => night(c) ? const Color(0xff69e79a) : const Color(0xff078446);
RoundedRectangleBorder shape(double r) => RoundedRectangleBorder(borderRadius: BorderRadius.circular(r));
TextStyle face(double s, [FontWeight w = FontWeight.w500, Color? c]) =>
    TextStyle(fontSize: s, fontWeight: w, color: c, height: 1.32, letterSpacing: 0);
const heavy = FontWeight.w700;
const semi = FontWeight.w600;
void notice(BuildContext c, String m) {
  final s = ScaffoldMessenger.of(c);
  s.hideCurrentSnackBar();
  s.showSnackBar(SnackBar(content: Text(m), behavior: SnackBarBehavior.floating, duration: const Duration(seconds: 3)));
}

final _emoji = RegExp(r'[\u{1f000}-\u{1faff}\u2600-\u27bf\ufe0f\u20e3]', unicode: true);

Widget _label(
  String text, {
  TextStyle? style,
  int maxLines = 1,
  TextAlign? textAlign,
  TextOverflow overflow = TextOverflow.ellipsis,
}) {
  if (!kIsWeb || !_emoji.hasMatch(text)) {
    return Text(text, style: style, maxLines: maxLines, overflow: overflow, textAlign: textAlign);
  }
  final spans = <InlineSpan>[];
  final plain = StringBuffer();
  void flush() {
    if (plain.isEmpty) return;
    spans.add(TextSpan(text: plain.toString()));
    plain.clear();
  }

  final size = (style?.fontSize ?? 15) * 1.25;
  for (final cluster in text.characters) {
    final png = _emoji.hasMatch(cluster) ? emojiPng(cluster) : null;
    if (png == null) {
      plain.write(cluster);
    } else {
      flush();
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Image.memory(png, width: size, height: size, excludeFromSemantics: true),
        ),
      );
    }
  }
  flush();
  return Text.rich(
    TextSpan(children: spans),
    semanticsLabel: text,
    style: style,
    maxLines: maxLines,
    overflow: overflow,
    textAlign: textAlign,
  );
}

enum Phase { idle, starting, connected, waiting, failed, stopping, reloading, unreachable }

typedef SourceInfo = ({String id, String name, bool remote, int count});

class RocketView extends StatefulWidget {
  const RocketView({
    super.key,
    required this.phase,
    required this.nodes,
    required this.selected,
    required this.stars,
    required this.down,
    required this.up,
    required this.when,
    required this.smart,
    required this.theme,
    required this.sources,
    required this.toggle,
    required this.choose,
    required this.favorite,
    required this.setSmart,
    required this.setTheme,
    required this.ping,
    required this.add,
    required this.scan,
    required this.remove,
    required this.refresh,
    this.advanced,
    this.proxyWindow,
    this.proxyProtocols,
    this.network,
    this.routing,
    this.systemProxy = '',
    this.clientVersion,
    this.checkUpdate,
    this.resizeWindow,
    this.demo = false,
    this.loading = false,
    this.mobileCamera = false,
    this.busy = false,
  });
  final Phase phase;
  final List<RocketNode> nodes;
  final List<SourceInfo> sources;
  final RocketNode? selected;
  final Set<String> stars;
  final int down;
  final int up;
  final DateTime? when;
  final bool smart;
  final bool demo;
  final bool loading;
  final bool mobileCamera;
  final bool busy;
  final ThemeMode theme;
  final VoidCallback toggle;
  final Future<void> Function() ping;
  final VoidCallback? advanced;
  final VoidCallback? proxyWindow;
  final ({bool tcp, bool udp})? proxyProtocols;
  final NetworkCall? network;
  final RoutingSummary? routing;
  final String systemProxy;
  final String? clientVersion;
  final VoidCallback? checkUpdate;
  final Future<bool> Function(bool compact)? resizeWindow;
  final ValueChanged<RocketNode> choose;
  final ValueChanged<RocketNode> favorite;
  final ValueChanged<String> remove;
  final ValueChanged<String> refresh;
  final ValueChanged<bool> setSmart;
  final ValueChanged<ThemeMode> setTheme;
  final Future<String?> Function() scan;
  final Future<bool> Function(RocketImport) add;
  @override
  State<RocketView> createState() => _RocketViewState();
}

class _RocketViewState extends State<RocketView> {
  bool collapsed = false;
  bool resizing = false;
  bool get desktopHost => widget.resizeWindow != null;

  Future<void> setCompact(bool compact) async {
    if (resizing) return;
    final resize = widget.resizeWindow;
    if (resize != null && !collapsed) {
      setState(() => resizing = true);
      try {
        if (await resize(compact).timeout(const Duration(seconds: 2))) return;
      } on Object {
        // Full screen and older hosts can still toggle the list in the page.
      } finally {
        if (mounted) setState(() => resizing = false);
      }
      if (!mounted) return;
    }
    setState(() {
      collapsed = compact;
      if (!compact && MediaQuery.sizeOf(context).width < 790) page = 1;
    });
  }

  Widget desktopBody(BuildContext c, bool wide) {
    // Follow the actual window width while AppKit animates the right edge.
    // Keep the list laid out at a readable width and clip only its viewport.
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final mainWidth = math.min(width, math.max(desktopHost ? 420.0 : 0.0, (width - 1) * .47));
        return TweenAnimationBuilder<double>(
          duration: MediaQuery.disableAnimationsOf(c) ? Duration.zero : const Duration(milliseconds: 240),
          curve: Curves.easeInOutCubic,
          tween: Tween(end: collapsed ? 0 : 1),
          builder: (context, progress, _) {
            final panel = (width - mainWidth) * progress;
            return Row(
              children: [
                Expanded(
                  child: Center(
                    child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 570), child: home(c, wide)),
                  ),
                ),
                if (panel > 1)
                  SizedBox(
                    width: panel,
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.centerLeft,
                        minWidth: math.max(360.0, panel),
                        maxWidth: math.max(360.0, panel),
                        child: Opacity(
                          opacity: math.min(1.0, panel / 260),
                          child: Row(
                            children: [
                              VerticalDivider(width: 1, color: line(c)),
                              Expanded(child: servers(c, true)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  int page = 0;
  int filter = 0;
  int sort = 0;
  final search = TextEditingController();
  final scroll = ScrollController();
  final history = <int>[];
  final upload = <int>[];
  bool probing = false;
  String protocol = '';
  @override
  void initState() {
    super.initState();
    sample();
  }

  @override
  void didUpdateWidget(RocketView old) {
    super.didUpdateWidget(old);
    if (widget.when != old.when) {
      history.clear();
      upload.clear();
    }
    if (widget.down != old.down || widget.up != old.up || history.isEmpty) sample();
  }

  void sample() {
    if (widget.demo && history.isEmpty && widget.when != null) {
      history.addAll([7, 9, 10, 9, 7, 8, 10, 9, 9, 11, 14, 12, 14, 12].map((x) => x * 1024000));
      upload.addAll([5, 10, 9, 6, 6, 8, 10, 10, 7, 5, 7, 10, 11, 9].map((x) => x * 115000));
    }
    history.add(widget.down);
    upload.add(widget.up);
    if (history.length > 22) {
      history.removeAt(0);
      upload.removeAt(0);
    }
  }

  @override
  void dispose() {
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  void resetList() {
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Future<void> adding() async {
    final done = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _Add(view: widget),
    );
    if (done == true && mounted) {
      setState(() {
        search.clear();
        filter = 0;
      });
      resetList();
      if (widget.demo) notice(context, '已在预览中添加，仅本次有效');
    }
  }

  void openSettings() {
    showDialog<void>(
      context: context,
      builder: (c) => _Preferences(view: widget),
    );
  }

  void showNetwork({bool openPolicy = false}) {
    showDialog<void>(
      context: context,
      builder: (_) => NetworkPanel(
        request: widget.network!,
        nodes: widget.nodes,
        mobile: widget.mobileCamera,
        openPolicy: openPolicy,
      ),
    );
  }

  Future<void> testDelay() async {
    if (probing) return;
    setState(() => probing = true);
    try {
      await widget.ping();
    } catch (_) {
      if (mounted) notice(context, '无法测量当前来源的 TCP 延迟，请稍后重试');
    } finally {
      if (mounted) setState(() => probing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context;
    final theme = Theme.of(c);
    final bg = night(c) ? darkBg : lightBg;
    final wide = MediaQuery.sizeOf(c).width >= 790;
    final desktop = wide || (desktopHost && page == 0);
    return Theme(
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(primary: accent(c), onSurface: ink(c), surface: paper(c)),
        textTheme: theme.textTheme.apply(bodyColor: ink(c), displayColor: ink(c)),
        iconTheme: IconThemeData(color: ink(c)),
        splashFactory: InkRipple.splashFactory,
      ),
      child: PopScope(
        canPop: wide || page == 0,
        onPopInvokedWithResult: (did, _) {
          if (!did && page != 0) setState(() => page = 0);
        },
        child: Scaffold(
          backgroundColor: bg,
          resizeToAvoidBottomInset: true,
          body: SafeArea(
            bottom: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1300),
                child: Column(
                  children: [
                    if (wide || page == 0) header(c, wide),
                    if (wide) Divider(height: 1, color: line(c)),
                    if (widget.proxyWindow != null && (wide || page == 0))
                      Container(
                        color: tint(c),
                        padding: EdgeInsets.symmetric(horizontal: wide ? 24 : 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: () async {
                                  try {
                                    await Clipboard.setData(const ClipboardData(text: '127.0.0.1:17890'));
                                    if (c.mounted) notice(c, '已复制 HTTP / SOCKS5 地址');
                                  } catch (_) {
                                    if (c.mounted) notice(c, '请手动复制 127.0.0.1:17890');
                                  }
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  child: Row(
                                    children: [
                                      Icon(Icons.copy_rounded, size: 15, color: accent(c)),
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            !wide
                                                ? '127.0.0.1:17890'
                                                : widget.proxyProtocols?.tcp == false
                                                ? 'SOCKS5    127.0.0.1:17890'
                                                : 'HTTP / SOCKS5    127.0.0.1:17890',
                                            style: face(14, semi, ink(c)),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (widget.proxyProtocols?.tcp == false)
                              Text(
                                widget.proxyProtocols!.udp ? '仅 UDP · SOCKS5' : 'TCP 和 UDP 均已关闭',
                                style: face(13, FontWeight.w500, hint(c)),
                              )
                            else if (wide)
                              Text(switch (widget.systemProxy) {
                                'active' => '系统网页代理已开启',
                                'paused' => '已暂停节点，流量直连',
                                'held' => '暂停时保留系统代理',
                                'auto' => '连接时自动设置系统代理',
                                'local' => '仅本地代理',
                                _ => '仅代理已配置的应用',
                              }, style: face(13, FontWeight.w500, hint(c))),
                            const SizedBox(width: 8),
                            if (widget.proxyProtocols?.tcp != false)
                              TextButton.icon(
                                onPressed: widget.phase == Phase.connected ? widget.proxyWindow : null,
                                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                                label: const Text('打开代理浏览器'),
                              ),
                          ],
                        ),
                      ),

                    Expanded(
                      child: wide || resizing
                          ? desktopBody(c, wide)
                          : page == 0
                          ? home(c, false)
                          : servers(c, false),
                    ),
                    if (widget.busy) const LinearProgressIndicator(minHeight: 2, color: violet),
                  ],
                ),
              ),
            ),
          ),
          bottomNavigationBar: desktop
              ? null
              : DecoratedBox(
                  decoration: BoxDecoration(
                    color: paper(c),
                    border: Border(top: BorderSide(color: line(c))),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Row(
                      children: [
                        for (int i = 0; i < 3; i++)
                          Expanded(
                            child: InkWell(
                              onTap: () => i == 2 ? openSettings() : setState(() => page = i),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      [
                                        if (page == 0) Icons.home_rounded else Icons.home_outlined,
                                        Icons.format_list_bulleted_rounded,
                                        Icons.settings_outlined,
                                      ][i],
                                      color: page == i ? accent(c) : hint(c),
                                      size: 25,
                                    ),
                                    const SizedBox(height: 3),
                                    Text(['首页', '节点', '设置'][i], style: face(12, semi, page == i ? accent(c) : hint(c))),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  Widget header(BuildContext c, bool wide) => Container(
    height: wide ? 66 : 58,
    padding: EdgeInsets.only(left: wide ? 28 : 18, right: wide ? 20 : 10),
    child: Row(
      children: [
        ShaderMask(
          shaderCallback: brandGradient.createShader,
          blendMode: BlendMode.srcIn,
          child: Icon(Icons.rocket_launch_rounded, color: Colors.white, size: wide ? 29 : 24),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Linkrocket', style: face(wide ? 25 : 22, FontWeight.w800, ink(c)).copyWith(letterSpacing: -.8)),
                  if (widget.demo)
                    Padding(
                      padding: const EdgeInsets.only(left: 9),
                      child: Tooltip(
                        message: '交互演示 · 不改变系统网络',
                        child: Text('预览', style: face(11, semi, hint(c))),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (widget.network != null)
          if (wide)
            TextButton.icon(
              onPressed: showNetwork,
              icon: const Icon(Icons.article_outlined, size: 19),
              label: const Text('日志与策略'),
            )
          else
            IconButton(tooltip: '日志与策略', onPressed: showNetwork, icon: const Icon(Icons.article_outlined)),
        if (wide || desktopHost)
          IconButton(
            tooltip: collapsed || !wide ? '展开节点列表' : '收起节点列表',
            onPressed: resizing ? null : () => setCompact(wide && !collapsed),
            icon: CustomPaint(size: const Size.square(23), painter: _PanelIcon(ink(c), collapsed || !wide)),
          ),
        IconButton(
          tooltip: night(c) ? '浅色模式' : '深色模式',
          icon: Icon(night(c) ? Icons.wb_sunny_outlined : Icons.dark_mode_outlined, color: ink(c)),
          onPressed: () => widget.setTheme(night(c) ? ThemeMode.light : ThemeMode.dark),
        ),
        if (wide || desktopHost)
          IconButton(
            tooltip: '设置',
            icon: Icon(Icons.settings_outlined, color: ink(c)),
            onPressed: openSettings,
          )
        else
          IconButton(
            tooltip: '添加节点',
            icon: Icon(Icons.add_rounded, size: 29, color: accent(c)),
            onPressed: adding,
          ),
      ],
    ),
  );

  Widget home(BuildContext c, bool wide) {
    final n = widget.selected;
    final p = widget.phase;
    final pause = widget.systemProxy == 'held';
    final resume = widget.systemProxy == 'paused';
    final label = switch (p) {
      Phase.idle => resume ? '已暂停 · 直连' : '未连接',
      Phase.starting => '连接中',
      Phase.stopping => pause ? '正在暂停' : '正在断开',
      Phase.connected =>
        widget.proxyWindow == null
            ? '已连接'
            : (widget.systemProxy == 'active' || widget.systemProxy == 'held')
            ? '系统代理已启动'
            : '本地代理已启动',
      Phase.failed => '连接失败',
      Phase.waiting => '等待网络',
      Phase.unreachable => '节点不可用',
      Phase.reloading => '切换中',
    };
    final led = switch (p) {
      Phase.connected => const Color(0xff1ccb68),
      Phase.failed || Phase.unreachable => const Color(0xffee5969),
      Phase.idle => hint(c),
      _ => const Color(0xffeeaa34),
    };
    return LayoutBuilder(
      builder: (c, box) {
        final h = box.maxHeight;
        final dense = h < 640;
        final margin = wide ? 36.0 : 20.0;
        final size = math.min(box.maxWidth * .60, (h * .356).clamp(152.0, 295.0));
        final showRule = widget.routing != null && widget.network != null;
        final gap = showRule && h < 510
            ? 8.0
            : dense
            ? 12.0
            : 18.0;
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: h),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: gap),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(shape: BoxShape.circle, color: led),
                            child: SizedBox.square(dimension: wide ? 15 : 13),
                          ),
                          const SizedBox(width: 10),
                          Text(label, style: face(wide ? 30 : 25, heavy, ink(c))),
                        ],
                      ),
                      const SizedBox(height: 5),
                      if (resume)
                        Text('直连时网站可见本机出口 IP', style: face(14, FontWeight.w500, hint(c)))
                      else if (pause && p == Phase.connected)
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          alignment: WrapAlignment.center,
                          spacing: 10,
                          children: [
                            _Elapsed(widget.when, wide),
                            Text('点击暂停后直连', style: face(14, FontWeight.w500, hint(c))),
                          ],
                        )
                      else
                        _Elapsed(widget.when, wide),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(vertical: gap),
                  child: _Orb(
                    size: size,
                    phase: p,
                    onTap: widget.sources.isEmpty ? adding : widget.toggle,
                    action: resume
                        ? '恢复节点代理'
                        : pause
                        ? '暂停节点并直连'
                        : null,
                  ),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: margin),
                  child: Column(
                    children: [
                      Material(
                        color: paper(c).withValues(alpha: .46),
                        shape: shape(14).copyWith(side: BorderSide(color: line(c), width: 1.4)),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () {
                            if (widget.sources.isEmpty) {
                              adding();
                              return;
                            }
                            if (!wide) {
                              if (desktopHost) {
                                unawaited(setCompact(false));
                              } else {
                                setState(() => page = 1);
                              }
                              return;
                            }
                            setState(() {
                              collapsed = false;
                              filter = 0;
                              search.clear();
                            });
                            final i = filterNodes(
                              widget.nodes,
                              widget.stars,
                              0,
                              '',
                              sort,
                            ).indexWhere((it) => it.id == n?.id);
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (scroll.hasClients) {
                                scroll.animateTo(
                                  (math.max(i, 0) * 72.0).clamp(0.0, scroll.position.maxScrollExtent),
                                  duration: const Duration(milliseconds: 260),
                                  curve: Curves.easeOut,
                                );
                              }
                            });
                          },
                          child: Container(
                            height: wide ? 57 : 51,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: Row(
                              children: [
                                if (n != null)
                                  _Flag(n, wide ? 32 : 27)
                                else
                                  Icon(Icons.add_circle_outline, color: accent(c)),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: _label(
                                    n?.name ?? (widget.loading ? '读取节点…' : '添加节点'),
                                    style: face(wide ? 18 : 16, semi, ink(c)),
                                  ),
                                ),
                                if (n != null && n.ms != 0) _Delay(n.ms),
                                const SizedBox(width: 7),
                                Icon(Icons.chevron_right, size: 20, color: hint(c)),
                              ],
                            ),
                          ),
                        ),
                      ),
                      SizedBox(height: gap),
                      Container(
                        padding: const EdgeInsets.all(3),
                        height: wide ? 52 : 46,
                        decoration: BoxDecoration(borderRadius: BorderRadius.circular(13), color: tint(c)),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final smart in [true, false])
                              Expanded(
                                child: Material(
                                  color: Colors.transparent,
                                  child: Ink(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(11),
                                      gradient: smart == widget.smart ? brandGradient : null,
                                    ),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(11),
                                      onTap: () => widget.setSmart(smart),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            smart ? Icons.alt_route_rounded : Icons.language_rounded,
                                            size: 19,
                                            color: smart == widget.smart ? Colors.white : hint(c),
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            smart ? '智能分流' : '全局代理',
                                            style: face(
                                              wide ? 16 : 14,
                                              semi,
                                              smart == widget.smart ? Colors.white : hint(c),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (showRule) ...[
                        SizedBox(height: dense ? 6 : 10),
                        _RuleSummary(
                          selection: widget.routing!,
                          smart: widget.smart,
                          paused: widget.systemProxy == 'paused',
                          onTap: () => showNetwork(openPolicy: true),
                        ),
                      ],
                      if (showRule) SizedBox(height: gap) else Divider(color: line(c), height: gap * 2.3),
                      IntrinsicHeight(
                        child: Row(
                          children: [
                            Expanded(child: _Traffic(false, widget.down, history.toList(), wide)),
                            VerticalDivider(width: 32, color: line(c)),
                            Expanded(child: _Traffic(true, widget.up, upload.toList(), wide)),
                          ],
                        ),
                      ),
                      SizedBox(height: gap),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget servers(BuildContext c, bool wide) {
    final types = <String, int>{};
    for (final node in widget.nodes) {
      if (node.kind.isNotEmpty) types.update(node.kind, (n) => n + 1, ifAbsent: () => 1);
    }
    final active = types.length > 1 && types.containsKey(protocol) ? protocol : '';
    final list = filterNodes(widget.nodes, widget.stars, filter, search.text, sort);
    if (active.isNotEmpty) list.removeWhere((n) => n.kind != active);
    final pad = wide ? 24.0 : 16.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(pad, wide ? 19 : 12, pad, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('节点', style: face(wide ? 27 : 24, heavy, ink(c))),
              const SizedBox(width: 9),
              DecoratedBox(
                decoration: BoxDecoration(color: tint(c), borderRadius: BorderRadius.circular(17)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  child: Text(list.length.toString(), style: face(14, semi, hint(c))),
                ),
              ),
              const Spacer(),
              if (types.length > 1)
                PopupMenuButton<String>(
                  tooltip: '按协议筛选',
                  initialValue: active,
                  onSelected: (v) {
                    setState(() => protocol = v);
                    resetList();
                  },
                  itemBuilder: (_) => [
                    for (final type in ['', ...(types.keys.toList()..sort())])
                      CheckedPopupMenuItem(
                        value: type,
                        checked: active == type,
                        child: Text(type.isEmpty ? '全部协议' : '$type · ${types[type]}'),
                      ),
                  ],
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                    decoration: BoxDecoration(
                      color: active.isEmpty ? tint(c) : accent(c).withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: wide ? 110 : 72),
                          child: Text(
                            active.isEmpty ? '协议' : active,
                            overflow: TextOverflow.ellipsis,
                            style: face(14, semi, accent(c)),
                          ),
                        ),
                        Icon(Icons.expand_more, size: 16, color: accent(c)),
                      ],
                    ),
                  ),
                ),
              PopupMenuButton<int>(
                tooltip: '排序',
                initialValue: sort,
                icon: Icon(Icons.swap_vert_rounded, color: ink(c)),
                onSelected: (i) {
                  setState(() => sort = i);
                  resetList();
                },
                itemBuilder: (_) => [
                  for (int i = 0; i < 3; i++) PopupMenuItem(value: i, child: Text(['默认顺序', '延迟优先', '按名称'][i])),
                ],
              ),
              const SizedBox(width: 5),
              Container(
                width: 46,
                height: 39,
                decoration: BoxDecoration(gradient: brandGradient, borderRadius: BorderRadius.circular(11)),
                child: IconButton(
                  onPressed: adding,
                  tooltip: '添加节点',
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.add, color: Colors.white, size: 26),
                ),
              ),
            ],
          ),
          SizedBox(height: wide ? 18 : 13),
          SizedBox(
            height: 44,
            child: TextField(
              controller: search,
              onChanged: (_) {
                setState(() {});
                resetList();
              },
              style: face(16, FontWeight.w400, ink(c)),
              decoration: InputDecoration(
                filled: true,
                fillColor: tint(c),
                prefixIcon: Icon(Icons.search, color: hint(c)),
                hintText: '搜索节点',
                hintStyle: face(16, FontWeight.w400, hint(c)),
                suffixIcon: search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清除',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          setState(search.clear);
                          resetList();
                        },
                      ),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
          SizedBox(height: wide ? 12 : 8),
          _RocketTabs(
            wide: wide,
            selected: filter,
            items: const [
              (value: 0, title: '全部', icon: Icons.format_list_bulleted_rounded),
              (value: 1, title: '收藏', icon: Icons.star_outline_rounded),
              (value: 2, title: '手动添加', icon: Icons.add_circle_outline_rounded),
              (value: 3, title: '订阅', icon: Icons.rss_feed_rounded),
            ],
            onSelected: (i) {
              setState(() => filter = i);
              resetList();
            },
          ),
          if (widget.loading) const LinearProgressIndicator(minHeight: 2, color: violet),
          Expanded(
            child: list.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.loading
                              ? '正在读取…'
                              : search.text.isNotEmpty
                              ? '没有找到匹配的节点'
                              : filter == 1
                              ? '点按星标收藏节点'
                              : '暂无节点',
                          style: face(15, FontWeight.w500, hint(c)),
                        ),
                        if (!widget.loading && filter != 1 && search.text.isEmpty)
                          TextButton(onPressed: adding, child: const Text('添加节点')),
                      ],
                    ),
                  )
                : Scrollbar(
                    controller: scroll,
                    child: ListView.builder(
                      controller: scroll,
                      itemCount: list.length,
                      padding: const EdgeInsets.only(top: 8),
                      itemBuilder: (_, i) {
                        final n = list[i];
                        final chosen = widget.selected?.id == n.id;
                        final starred = widget.stars.contains(n.id);
                        return Material(
                          key: ValueKey(n.id),
                          color: chosen ? accent(c).withValues(alpha: night(c) ? 0.17 : .10) : Colors.transparent,
                          shape: shape(13),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(13),
                            onTap: () {
                              widget.choose(n);
                              if (!wide) setState(() => page = 0);
                            },
                            child: Container(
                              padding: EdgeInsets.symmetric(horizontal: wide ? 12 : 7),
                              height: wide ? 72 : 67,
                              decoration: BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(color: chosen ? Colors.transparent : line(c), width: .7),
                                ),
                              ),
                              child: Row(
                                children: [
                                  _Flag(n, wide ? 38 : 32),
                                  SizedBox(width: wide ? 13 : 9),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        _label(n.name, style: face(wide ? 17 : 15, semi, ink(c))),
                                        const SizedBox(height: 3),
                                        _label(n.caption, style: face(wide ? 13 : 12, FontWeight.w400, hint(c))),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  _Delay(n.ms),
                                  IconButton(
                                    tooltip: starred ? '取消收藏' : '收藏节点',
                                    onPressed: () => widget.favorite(n),
                                    icon: Icon(
                                      starred ? Icons.star_rounded : Icons.star_border_rounded,
                                      size: wide ? 24 : 21,
                                      color: starred ? const Color(0xffffad23) : hint(c),
                                    ),
                                  ),
                                  Icon(
                                    chosen ? Icons.check_circle_rounded : Icons.radio_button_off,
                                    size: wide ? 24 : 20,
                                    color: chosen ? accent(c) : hint(c).withValues(alpha: .54),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
          Divider(height: 1, color: line(c)),
          SizedBox(
            height: wide ? 68 : 55,
            child: TextButton.icon(
              onPressed: widget.nodes.isEmpty || probing ? null : testDelay,
              icon: probing
                  ? const SizedBox.square(dimension: 17, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.bolt_rounded),
              label: Text(
                probing
                    ? '测速中…'
                    : widget.demo
                    ? '模拟测速'
                    : '当前来源 · TCP 直连测速',
                style: face(16, semi),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
