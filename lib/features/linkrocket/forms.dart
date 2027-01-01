part of 'dashboard.dart';

Widget _panel(BuildContext c, String title, List<Widget> contents, {VoidCallback? back, bool busy = false}) {
  final small = MediaQuery.sizeOf(c).width < 580;
  return Dialog(
    insetPadding: EdgeInsets.symmetric(horizontal: small ? 12 : 40, vertical: 24),
    shape: shape(24),
    backgroundColor: paper(c),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 515),
      child: SingleChildScrollView(
        padding: EdgeInsets.all(small ? 18 : 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (back != null)
                  IconButton(tooltip: '返回', onPressed: busy ? null : back, icon: const Icon(Icons.chevron_left)),
                Expanded(child: Text(title, style: face(small ? 21 : 25, heavy, ink(c)))),
                IconButton(
                  tooltip: '关闭',
                  onPressed: busy ? null : () => Navigator.pop(c),
                  icon: Icon(Icons.close, color: hint(c)),
                ),
              ],
            ),
            const SizedBox(height: 16),
            ...contents,
          ],
        ),
      ),
    ),
  );
}

class _Preferences extends StatefulWidget {
  const _Preferences({required this.view});
  final RocketView view;
  @override
  State<_Preferences> createState() => _PreferencesState();
}

class _PreferencesState extends State<_Preferences> {
  late ThemeMode mode = widget.view.theme;
  late bool smart = widget.view.smart;
  late ({bool tcp, bool udp})? protocols = widget.view.proxyProtocols;
  bool saving = false;
  String? protocolError;

  Future<void> changeProtocol(String op, bool enabled) async {
    setState(() {
      saving = true;
      protocolError = null;
    });
    try {
      final result = await widget.view.network!({'op': op, 'value': enabled});
      protocols = (tcp: result['tcpProxy'] as bool, udp: result['udpProxy'] as bool);
    } catch (e) {
      protocolError = e is FormatException && e.message.isNotEmpty ? e.message : '未能确认代理设置，请重新打开设置查看。';
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext c) {
    final v = widget.view;
    final version = v.clientVersion ?? const String.fromEnvironment('LINKROCKET_VERSION', defaultValue: '0.2.13');
    return _panel(c, '设置', [
      if (v.proxyWindow != null) ...[
        Text('应用代理', style: face(15, semi, accent(c))),
        const SizedBox(height: 8),
        SelectableText(protocols?.tcp == false ? 'SOCKS5   127.0.0.1:17890' : 'HTTP / SOCKS5   127.0.0.1:17890'),
        const SizedBox(height: 6),
        if (protocols != null && v.network != null) ...[
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('TCP 代理'),
            subtitle: Text(v.clientVersion != null ? '支持 HTTP 和 SOCKS5。关闭后恢复原系统网页代理。' : '支持 HTTP 和 SOCKS5，供浏览器等应用使用。'),
            value: protocols!.tcp,
            onChanged: saving ? null : (value) => changeProtocol('setTCP', value),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('UDP 代理'),
            subtitle: const Text('仅适用于支持 SOCKS5 UDP 转发的应用和节点，系统网页代理不会接管 UDP。'),
            value: protocols!.udp,
            onChanged: saving ? null : (value) => changeProtocol('setUDP', value),
          ),
          Text(saving ? '正在应用设置…' : '更改会重启运行中的代理。两项都关闭时断开连接。', style: face(12, FontWeight.w400, hint(c))),
          if (protocolError != null) Text(protocolError!, style: face(13, semi, Theme.of(c).colorScheme.error)),
        ] else
          Text(
            v.systemProxy.isNotEmpty || Theme.of(c).platform == TargetPlatform.macOS
                ? '连接时默认设置系统网页代理。暂停后保留本机代理并直连，退出时恢复。可在菜单栏选择「完全断开并还原」。'
                : '启动后可打开独立的代理浏览器，或在其他应用中填写上方地址。系统代理保持不变。关闭控制窗口会停止代理。',
            style: face(13, FontWeight.w400, hint(c)),
          ),
        if (v.clientVersion != null && v.network != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.apps_outlined, color: accent(c)),
            title: const Text('代理软件列表'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () =>
                showDialog<void>(context: c, barrierDismissible: false, builder: (_) => _Applications(v.network!)),
          ),
        Divider(height: 28, color: line(c)),
      ],
      Text('外观', style: face(15, semi, hint(c))),
      const SizedBox(height: 10),
      SegmentedButton<ThemeMode>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: ThemeMode.system, label: Text('跟随系统')),
          ButtonSegment(value: ThemeMode.light, label: Text('浅色')),
          ButtonSegment(value: ThemeMode.dark, label: Text('深色')),
        ],
        selected: {mode},
        onSelectionChanged: (s) {
          setState(() => mode = s.first);
          v.setTheme(mode);
        },
      ),
      const SizedBox(height: 14),
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: const Text('智能分流'),
        subtitle: Text(smart ? '按区域和规则分流' : '全局代理'),
        value: smart,
        onChanged: (value) {
          setState(() => smart = value);
          v.setSmart(value);
        },
      ),
      Divider(color: line(c), height: 28),
      Text('节点来源', style: face(15, semi, hint(c))),
      const SizedBox(height: 8),
      if (v.sources.isEmpty) const Text('还没有添加节点'),
      for (final s in v.sources)
        Row(
          children: [
            Icon(s.remote ? Icons.link : Icons.edit_outlined, color: accent(c), size: 20),
            const SizedBox(width: 10),
            Expanded(child: _label(s.name, style: face(15, semi, ink(c)))),
            Text('${s.count} 个', style: face(13, FontWeight.w500, hint(c))),
            if (s.remote && v.network != null)
              IconButton(
                tooltip: '订阅地址',
                onPressed: () => showDialog<void>(
                  context: c,
                  builder: (_) => _Address(id: s.id, request: v.network!),
                ),
                icon: const Icon(Icons.link_rounded),
              ),
            if (s.remote)
              IconButton(
                tooltip: '更新订阅',
                icon: const Icon(Icons.refresh_rounded),
                onPressed: () {
                  Navigator.pop(c);
                  v.refresh(s.id);
                },
              ),
            IconButton(
              tooltip: '移除来源',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: () async {
                final confirm = await showDialog<bool>(
                  context: c,
                  builder: (ctx) => AlertDialog(
                    title: const Text('移除来源？'),
                    content: _label('将删除「${s.name}」及其中的所有节点。如果正在使用该来源，连接会断开。', maxLines: 6),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
                      TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('移除')),
                    ],
                  ),
                );
                if (confirm == true && c.mounted) {
                  Navigator.pop(c);
                  v.remove(s.id);
                }
              },
            ),
          ],
        ),
      if (v.advanced != null)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('高级设置'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            Navigator.pop(c);
            v.advanced!();
          },
        ),
      if (v.checkUpdate != null)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('检查更新'),
          subtitle: const Text('从 GitHub 检查新版本，确认后自动安装并重启'),
          trailing: const Icon(Icons.system_update_alt_rounded),
          onTap: v.busy ? null : v.checkUpdate,
        ),
      Divider(color: line(c), height: 28),
      Text(
        v.proxyWindow != null
            ? 'Linkrocket $version · Hiddify Core 5.9.15 · Xray 26.12.22'
            : v.demo
            ? 'Linkrocket 交互预览 · 网络状态和数据均为模拟，关闭后重置。'
            : 'Linkrocket · 基于 Hiddify 5.9.15 · 许可含附加条款',
        style: face(13, FontWeight.w400, hint(c)),
      ),
      if (!v.demo)
        TextButton(
          onPressed: () => showLicensePage(
            context: c,
            applicationName: 'Linkrocket',
            applicationVersion: '$version · Hiddify 5.9.15',
          ),
          child: const Text('开源许可'),
        ),
    ]);
  }
}

class _Add extends StatefulWidget {
  const _Add({required this.view});
  final RocketView view;
  @override
  State<_Add> createState() => _AddState();
}

class _AddState extends State<_Add> {
  int step = 0;
  bool saving = false;
  bool automatic = true;
  bool vision = true;
  int interval = 12;
  String security = 'reality';
  String transport = 'tcp';
  final values = <String, TextEditingController>{};
  TextEditingController field(String label) =>
      values.putIfAbsent(label, () => TextEditingController(text: label == '端口' ? '443' : ''));
  String? error;
  @override
  void dispose() {
    for (final ctl in values.values) {
      ctl.dispose();
    }
    super.dispose();
  }

  void go(int i) {
    if (mounted) {
      setState(() {
        step = i;
        error = null;
      });
    }
  }

  Future<void> paste(String label) async {
    try {
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
      if (!mounted) return;
      if (text.isEmpty) {
        setState(() => error = '剪贴板为空，请手动粘贴');
        return;
      }
      field(label).text = text;
    } catch (_) {
      if (mounted) setState(() => error = '无法读取剪贴板，请手动粘贴');
    }
  }

  Future<void> scan() async {
    try {
      final text = await widget.view.scan();
      if (text == null || !mounted) return;
      field('链接').text = text;
      go(1);
    } catch (_) {
      if (mounted) setState(() => error = '未识别到二维码，请重新选择清晰的图片');
    }
  }

  Future<void> submit() async {
    if (saving) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final data = switch (step) {
        3 => parseImport(
          field('订阅地址').text,
          subscription: true,
          name: field('订阅名称').text,
          hours: automatic ? interval : 0,
        ),
        4 => parseImport(manualUri(values.map((k, v) => MapEntry(k, v.text.trim())), security, transport, vision)),
        _ => parseImport(field('链接').text),
      };
      final ok = await widget.view.add(data);
      if (mounted && ok) {
        Navigator.pop(context, true);
        return;
      }
      error = '导入失败，请检查链接或节点参数';
    } on FormatException catch (e) {
      error = e.message;
    } catch (_) {
      error = '无法保存，请检查输入后重试';
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget input(String label, {String? placeholder, bool clip = false, bool secret = false, int lines = 1}) {
    final c = context;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: face(14, semi, hint(c))),
          const SizedBox(height: 7),
          TextField(
            controller: field(label),
            enabled: !saving,
            maxLines: lines,
            autocorrect: false,
            enableSuggestions: false,
            obscureText: secret,
            keyboardType: label == '端口' ? TextInputType.number : TextInputType.text,
            style: face(16, FontWeight.w400, ink(c)),
            decoration: InputDecoration(
              hintText: placeholder,
              hintStyle: face(15, FontWeight.w400, hint(c)),
              suffixIcon: clip
                  ? IconButton(
                      tooltip: '粘贴',
                      onPressed: () => paste(label),
                      icon: const Icon(Icons.content_paste_rounded, size: 21),
                    )
                  : null,
              filled: true,
              fillColor: tint(c),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              border: OutlineInputBorder(borderSide: BorderSide.none, borderRadius: BorderRadius.circular(12)),
              focusedBorder: OutlineInputBorder(
                borderSide: BorderSide(color: accent(c), width: 1.4),
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget option(IconData icon, String label, String sub, VoidCallback action) {
    final c = context;
    return InkWell(
      onTap: action,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Row(
          children: [
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: accent(c).withValues(alpha: .11),
              ),
              child: Icon(icon, color: accent(c), size: 26),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: face(17, semi, ink(c))),
                  const SizedBox(height: 4),
                  Text(sub, style: face(13, FontWeight.w400, hint(c))),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: hint(c)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext c) {
    final v = widget.view;
    final divider = Divider(height: 1, color: line(c));
    return PopScope(
      canPop: !saving,
      child: _panel(
        c,
        ['添加节点', '粘贴链接', '', '添加订阅', '手动添加 VLESS'][step],
        [
          if (step == 0) ...[
            option(Icons.content_paste_rounded, '从剪贴板导入', '支持 VLESS 链接和订阅地址', () {
              go(1);
              paste('链接');
            }),
            divider,
            option(Icons.qr_code_scanner_rounded, '识别二维码', v.mobileCamera ? '扫描节点或订阅二维码' : '从图片导入', scan),
            divider,
            option(Icons.link_rounded, '添加订阅', '通过网址获取节点', () => go(3)),
            divider,
            option(Icons.edit_outlined, '手动添加', '填写 VLESS 参数', () => go(4)),
          ],
          if (step == 1) input('链接', placeholder: 'vless://… 或 https://…', clip: true, lines: 4),
          if (step == 3) ...[
            input('订阅名称', placeholder: '可选'),
            input('订阅地址', placeholder: 'https://example.com/sub', clip: true),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.schedule_rounded),
              title: const Text('自动更新'),
              value: automatic,
              onChanged: (b) => setState(() => automatic = b),
            ),
            if (automatic) ...[
              divider,
              Row(
                children: [
                  const Text('更新间隔'),
                  const Spacer(),
                  DropdownButton<int>(
                    value: interval,
                    underline: const SizedBox(),
                    items: [
                      for (final t in [1, 6, 12, 24, 48]) DropdownMenuItem(value: t, child: Text('每 $t 小时')),
                    ],
                    onChanged: (t) => setState(() => interval = t!),
                  ),
                ],
              ),
            ],
          ],
          if (step == 4) ...[
            input('名称', placeholder: '我的节点'),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: input('地址', placeholder: 'example.com')),
                const SizedBox(width: 10),
                SizedBox(width: 88, child: input('端口')),
              ],
            ),
            input('UUID', clip: true, secret: true),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                DropdownButton<String>(
                  value: transport,
                  items: [
                    for (final t in ['tcp', 'ws', 'grpc']) DropdownMenuItem(value: t, child: Text(t.toUpperCase())),
                  ],
                  onChanged: (t) => setState(() => transport = t!),
                ),
                DropdownButton<String>(
                  value: security,
                  items: [
                    for (final t in ['reality', 'tls', 'none'])
                      DropdownMenuItem(value: t, child: Text(t.toUpperCase())),
                  ],
                  onChanged: (t) => setState(() => security = t!),
                ),
              ],
            ),
            if (security != 'none' && transport == 'tcp')
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('XTLS Vision'),
                value: vision,
                onChanged: (b) => setState(() => vision = b),
              ),
            if (security != 'none') input('SNI'),
            if (security == 'reality') ...[input('公钥', clip: true), input('Short ID')],
            if (transport == 'ws') ...[input('Host'), input('路径')],
            if (transport == 'grpc') input('服务名'),
          ],
          if (v.demo && step != 0) Text('演示模式 · 请使用示例数据，不会下载订阅。', style: face(13, FontWeight.w400, hint(c))),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(error!, style: face(14, semi, Theme.of(c).colorScheme.error)),
            ),
          if (step != 0) ...[
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      shape: shape(12),
                      backgroundColor: tint(c),
                      foregroundColor: ink(c),
                    ),
                    onPressed: saving ? null : () => Navigator.pop(c),
                    child: const Text('取消'),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      shape: shape(12),
                      backgroundColor: violet,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: saving ? null : submit,
                    child: Text(
                      saving
                          ? '正在保存…'
                          : step == 3
                          ? '添加订阅'
                          : '导入节点',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
        back: step == 0 ? null : () => go(0),
        busy: saving,
      ),
    );
  }
}
