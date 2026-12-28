part of 'dashboard.dart';

typedef NetworkCall = Future<Map<String, dynamic>> Function(Map<String, dynamic> request);

class _Address extends StatefulWidget {
  const _Address({required this.id, required this.request});
  final String id;
  final NetworkCall request;
  @override
  State<_Address> createState() => _AddressState();
}

class _AddressState extends State<_Address> {
  String? value;
  String? note;
  bool busy = false;
  Future<void> read(bool copy) async {
    if (!copy && value != null) {
      setState(() {
        value = null;
        note = null;
      });
      return;
    }
    setState(() => busy = true);
    try {
      final link = value ?? (await widget.request({'op': 'address', 'id': widget.id}))['address'] as String;
      if (!mounted) return;
      if (copy) {
        await Clipboard.setData(ClipboardData(text: link));
      }
      if (!mounted) return;
      setState(() {
        if (!copy) value = link;
        note = copy ? '已复制。请留意剪贴板同步。' : null;
      });
    } catch (_) {
      if (mounted) setState(() => note = '未能读取或复制地址，可选择显示后手动复制。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext c) => _panel(c, '订阅地址', [
    const Text('地址中可能含有访问令牌，请勿分享或截图。'),
    const SizedBox(height: 14),
    Container(
      decoration: BoxDecoration(color: tint(c), borderRadius: BorderRadius.circular(12)),
      padding: const EdgeInsets.all(14),
      child: SelectableText(value ?? 'https://••••••••/••••••••'),
    ),
    if (note != null) Text(note!),
    const SizedBox(height: 14),
    Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        TextButton(onPressed: busy ? null : () => read(false), child: Text(value == null ? '显示地址' : '隐藏地址')),
        FilledButton(onPressed: busy ? null : () => read(true), child: const Text('复制地址')),
      ],
    ),
  ]);
}

class NetworkPanel extends StatefulWidget {
  const NetworkPanel({
    required this.request,
    required this.nodes,
    this.mobile = false,
    this.openPolicy = false,
    super.key,
  });
  final NetworkCall request;
  final List<RocketNode> nodes;
  final bool mobile;
  final bool openPolicy;
  @override
  State<NetworkPanel> createState() => _NetworkPanelState();
}

class _NetworkPanelState extends State<NetworkPanel> {
  Timer? timer;
  bool loading = true;
  bool busy = false;
  bool recording = false;
  bool smart = true;
  bool running = false;
  late int tab = widget.openPolicy ? 1 : 0;
  int filter = 0;
  int serial = 0;
  bool polling = false;
  String savedPreset = 'sr_cnip_ad';
  int presetFilter = 0;
  bool customDirty = false;
  bool canEnhance = false;
  bool enhanced = false;
  bool savedEnhanced = false;
  bool showGroups = false;
  bool get dirty => customDirty || enhanced != savedEnhanced || preset != savedPreset || match.text.trim().isNotEmpty;
  bool direct = true;
  String query = '';
  String preset = 'sr_cnip_ad';
  String? error;
  List<Map<String, dynamic>> visits = [];
  List<Map<String, dynamic>> rules = [];
  Map<String, dynamic> choices = {};
  Map<String, dynamic> defaults = {};
  Map<String, String> bindings = {};
  final match = TextEditingController();
  @override
  void initState() {
    super.initState();
    update('activity');
    timer = Timer.periodic(const Duration(milliseconds: 1800), (_) {
      if (!busy && !polling && tab == 0) update('activity');
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    match.dispose();
    super.dispose();
  }

  Future<void> update(String op, [Map<String, dynamic> extra = const {}]) async {
    final seq = ++serial;
    final read = op == 'activity';
    if (read) {
      polling = true;
    } else {
      polling = false;
      setState(() {
        busy = true;
        error = null;
      });
    }
    try {
      final r = await widget.request({'op': op, ...extra});
      if (!mounted || serial != seq) return;
      setState(() {
        if (loading || op == 'policy') {
          error = null;
          final p = r['policy'] as Map;
          final book = r['preset'] as Map?;
          choices = Map<String, dynamic>.from(book?['choices'] as Map? ?? {});
          defaults = Map<String, dynamic>.from(book?['groups'] as Map? ?? {});
          bindings = Map<String, String>.from(p['groups'] as Map? ?? {});
          preset = (p['preset'] as String?)?.isNotEmpty == true ? p['preset'] as String : 'sr_cnip_ad';
          rules = [for (final it in p['rules'] as List? ?? []) Map<String, dynamic>.from(it as Map)];
          canEnhance = book?['enhancedAvailable'] == true;
          savedEnhanced = enhanced = canEnhance && p['enhanced'] == true;
          savedPreset = preset;
          customDirty = false;
          if (tab == 1 && choices.isEmpty) tab = 2;
        }
        loading = false;
        recording = r['recording'] == true;
        running = r['running'] == true;
        smart = r['smart'] == true;
        visits = (r['visits'] as List).cast<Map<String, dynamic>>();
      });
    } catch (e) {
      if (mounted && seq == serial) setState(() => error = e is FormatException ? e.message : '本机服务暂时不可用');
    } finally {
      if (mounted && seq == serial) {
        setState(() {
          busy = false;
          polling = false;
        });
      }
    }
  }

  void change(VoidCallback fn) {
    setState(() {
      customDirty = true;
      error = null;
      fn();
    });
  }

  void add() {
    final text = match.text.trim();
    if (text.isEmpty) return;
    change(() {
      rules.insert(0, {'match': text, 'direct': direct});
      match.clear();
    });
  }

  Widget logs(BuildContext c) {
    final shown = visits.where((r) {
      final route = r['blocked'] == true
          ? 3
          : r['via'] == ''
          ? 1
          : 2;
      return (filter == 0 || route == filter) && '${r['host']} ${r['via']}'.toLowerCase().contains(query);
    }).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Switch(value: recording, onChanged: busy ? null : (v) => update('record', {'value': v})),
            const SizedBox(width: 8),
            Text(recording ? '正在记录' : '记录连接', style: face(15, semi, ink(c))),
            const Spacer(),
            TextButton(onPressed: visits.isEmpty || busy ? null : () => update('clear'), child: const Text('清空')),
          ],
        ),
        Text(
          widget.mobile
              ? '显示最近 300 条核心出站记录，关闭即清空此列表。开启时核心日志级别可能升至信息级。被拦截的请求可能不显示。'
              : '仅在本机内存保留最近 300 条，关闭记录即清空。切换记录会重启运行中的代理。',
          style: face(12, FontWeight.w400, hint(c)),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: '搜索域名、IP 或节点',
                  prefixIcon: Icon(Icons.search_rounded),
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) => setState(() => query = v.toLowerCase().trim()),
              ),
            ),
            const SizedBox(width: 14),
            DropdownButton<int>(
              value: filter,
              onChanged: (v) => setState(() => filter = v!),
              items: [
                for (var i = 0; i < 4; i++) DropdownMenuItem(value: i, child: Text(['全部', '直连', '节点', '拦截'][i])),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: shown.isEmpty
              ? Center(
                  child: Text(
                    !recording
                        ? '开启记录后，在浏览器打开网站'
                        : !running
                        ? '请先连接节点'
                        : visits.isEmpty
                        ? '等待应用发起新连接'
                        : '没有匹配的记录',
                    style: face(14, semi, hint(c)),
                  ),
                )
              : ListView.separated(
                  itemCount: shown.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: line(c)),
                  itemBuilder: (_, i) {
                    final r = shown[i];
                    final at = DateTime.fromMillisecondsSinceEpoch(
                      r['at'] as int,
                    ).toLocal().toString().substring(11, 19);
                    final via = r['via'] as String;
                    final blocked = r['blocked'] == true;
                    final color = blocked
                        ? const Color(0xffd75160)
                        : via.isEmpty
                        ? ok(c)
                        : accent(c);
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        children: [
                          Text(at, style: face(12, FontWeight.w400, hint(c))),
                          const SizedBox(width: 12),
                          Expanded(flex: 5, child: SelectableText(r['host'] as String, style: face(14, semi, ink(c)))),
                          const SizedBox(width: 8),
                          Flexible(
                            flex: 3,
                            fit: FlexFit.tight,
                            child: _label(
                              blocked
                                  ? '已拦截'
                                  : via.isEmpty
                                  ? '直连'
                                  : '节点 · $via',
                              textAlign: TextAlign.end,
                              maxLines: 2,
                              style: face(13, semi, color),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        Text(
          widget.mobile ? '核心只报告部分出站事件。日志不保证网页成功响应。' : '只显示进入代理的连接。出口表示分流结果，网页仍可能连接失败。',
          style: face(12, FontWeight.w400, hint(c)),
        ),
      ],
    );
  }

  Widget custom(BuildContext c) => ListView(
    children: [
      if (preset == 'lazy_group')
        ExpansionTile(
          initiallyExpanded: showGroups,
          onExpansionChanged: (expanded) => showGroups = expanded,
          tilePadding: EdgeInsets.zero,
          title: const Text('服务策略组'),
          subtitle: Text(widget.mobile ? '分组可选择当前节点或直连' : '可指定节点，失效或移除后使用当前节点'),
          children: [
            for (final d in defaults.entries)
              Row(
                children: [
                  SizedBox(width: 95, child: Text(d.key, overflow: TextOverflow.ellipsis)),
                  Expanded(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      value: binding(d.key, d.value as String),
                      onChanged: (v) => change(() => bindings[d.key] = v!),
                      items: [
                        const DropdownMenuItem(value: 'proxy', child: Text('当前节点')),
                        const DropdownMenuItem(value: 'direct', child: Text('直连')),
                        if (!widget.mobile)
                          for (final node in widget.nodes)
                            DropdownMenuItem(value: node.id, child: _label('${node.name} · ${node.caption}')),
                      ],
                    ),
                  ),
                ],
              ),
          ],
        ),
      if (preset == 'lazy_group') Divider(height: 26, color: line(c)),
      Text('自定义规则  ·  ${rules.length} / 200', style: face(15, semi, ink(c))),
      const SizedBox(height: 5),
      Text('支持域名及其子域、IP 和 CIDR 网段。新规则排在前面，域名优先匹配，局域网 IP 保持直连。', style: face(13, FontWeight.w400, hint(c))),
      const SizedBox(height: 10),
      Row(
        children: [
          Expanded(
            child: TextField(
              controller: match,
              onChanged: (_) => setState(() => error = null),
              onSubmitted: (_) => add(),
              decoration: InputDecoration(
                filled: true,
                fillColor: tint(c),
                isDense: true,
                hintText: 'example.com',
                border: OutlineInputBorder(borderSide: BorderSide.none, borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
          const SizedBox(width: 10),
          DropdownButton<bool>(
            value: direct,
            onChanged: (v) => setState(() => direct = v!),
            items: const [
              DropdownMenuItem(value: true, child: Text('直连')),
              DropdownMenuItem(value: false, child: Text('节点')),
            ],
          ),
          IconButton(
            tooltip: '添加规则',
            onPressed: add,
            icon: Icon(Icons.add_circle_outline, color: accent(c)),
          ),
        ],
      ),
      for (var i = 0; i < rules.length; i++)
        Row(
          children: [
            Expanded(child: Text(rules[i]['match'] as String)),
            TextButton(
              onPressed: () => change(() => rules[i]['direct'] = rules[i]['direct'] != true),
              child: Text(rules[i]['direct'] == true ? '直连' : '节点'),
            ),
            IconButton(
              tooltip: '上移',
              onPressed: i == 0 ? null : () => change(() => rules.insert(i - 1, rules.removeAt(i))),
              icon: const Icon(Icons.arrow_upward_rounded),
            ),
            IconButton(
              tooltip: '删除规则',
              onPressed: () => change(() => rules.removeAt(i)),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
    ],
  );

  String binding(String key, String def) {
    final v = bindings[key] ?? def;
    return v == 'direct' || widget.nodes.any((n) => n.id == v) ? v : 'proxy';
  }

  Future<void> save() async {
    if (match.text.trim().isNotEmpty) {
      if (tab != 2) {
        setState(() {
          tab = 2;
          error = '有尚未添加的自定义规则，请确认或清空输入后再保存。';
        });
        return;
      }
      add();
    }
    await update('policy', {
      'policy': {
        'preset': choices.isEmpty ? '' : preset,
        'groups': bindings,
        'rules': rules,
        if (canEnhance) 'enhanced': enhanced,
      },
    });
    if (!mounted) return;
    if (error != null && customDirty) setState(() => tab = 2);
    if (widget.openPolicy && error == null && !dirty && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    }
  }

  Widget policy(BuildContext c) {
    final option = choices[preset] as Map?;
    final status = !smart
        ? '切回智能分流后生效'
        : dirty
        ? running
              ? '保存会重启代理'
              : '有未保存的修改'
        : option != null
        ? "Johnshall · ${option['count']} 条离线规则"
        : '策略已保存';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: tab == 2
              ? custom(c)
              : _PresetPicker(
                  choices: choices,
                  selected: preset,
                  enhanced: enhanced,
                  onEnhance: canEnhance
                      ? (value) => setState(() {
                          enhanced = value;
                          error = null;
                        })
                      : null,
                  saved: savedPreset,
                  filter: presetFilter,
                  onFilter: (v) => setState(() => presetFilter = v),
                  onSelect: (id) => setState(() {
                    preset = id;
                    error = null;
                  }),
                ),
        ),
        if (tab == 1 && preset.startsWith('lazy'))
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('仅按域名和 IP 分流，不匹配请求头、网址正则或 ASN。', style: face(12, FontWeight.w400, hint(c))),
          ),
        if (tab == 1 && preset == 'lazy_group')
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() {
                tab = 2;
                showGroups = true;
              }),
              icon: const Icon(Icons.tune_rounded, size: 17),
              label: const Text('配置服务策略组'),
            ),
          ),
        Divider(height: 20, color: line(c)),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(option?['title'] as String? ?? '区域分流', style: face(14, semi, ink(c))),
                  const SizedBox(height: 3),
                  Text(status, style: face(12, FontWeight.w400, !smart || dirty ? accent(c) : hint(c))),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: !dirty || busy ? null : save,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                backgroundColor: accent(c),
                foregroundColor: night(c) ? darkBg : Colors.white,
                shape: shape(13),
              ),
              child: Text(dirty ? '保存策略' : '已保存', style: const TextStyle(fontWeight: semi)),
            ),
          ],
        ),
      ],
    );
  }

  Widget tabs(BuildContext c, bool wide) {
    const titles = ['连接日志', '分流策略', '自定义'];
    const icons = [Icons.receipt_long_rounded, Icons.alt_route_rounded, Icons.tune_rounded];
    return Row(
      children: [
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(color: tint(c), borderRadius: BorderRadius.circular(14)),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Row(
                children: [
                  for (var i = 0; i < titles.length; i++)
                    if (i != 1 || loading || choices.isNotEmpty)
                      Expanded(
                        child: Semantics(
                          selected: tab == i,
                          child: TextButton(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              minimumSize: const Size(0, 40),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: shape(11),
                              foregroundColor: tab == i ? accent(c) : hint(c),
                              backgroundColor: tab == i ? paper(c) : Colors.transparent,
                            ),
                            onPressed: () {
                              if (tab == i || busy) return;
                              FocusScope.of(c).unfocus();
                              setState(() {
                                tab = i;
                                if (tab == 0) query = '';
                              });
                            },
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (wide) ...[Icon(icons[i], size: 18), const SizedBox(width: 7)],
                                Flexible(
                                  child: Text(
                                    titles[i],
                                    style: TextStyle(fontSize: wide ? 15 : 13, fontWeight: semi),
                                  ),
                                ),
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
        const SizedBox(width: 4),
        IconButton(
          tooltip: '关闭',
          onPressed: busy ? null : () => Navigator.pop(c),
          icon: Icon(Icons.close_rounded, color: hint(c)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext c) {
    final wide = MediaQuery.sizeOf(c).width >= 640;
    return Dialog(
      insetPadding: EdgeInsets.all(wide ? 22 : 10),
      backgroundColor: paper(c),
      shape: shape(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760, maxHeight: 680),
        child: Padding(
          padding: EdgeInsets.all(wide ? 22 : 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              tabs(c, wide),
              const SizedBox(height: 12),
              if (error != null) Text(error!, style: const TextStyle(color: Color(0xffcf374d))),
              if (busy) const LinearProgressIndicator(),
              Expanded(
                child: loading
                    ? Center(
                        child: error == null
                            ? const CircularProgressIndicator()
                            : TextButton(
                                onPressed: polling ? null : () => update('activity'),
                                child: const Text('重新加载'),
                              ),
                      )
                    : AbsorbPointer(absorbing: busy, child: tab == 0 ? logs(c) : policy(c)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
