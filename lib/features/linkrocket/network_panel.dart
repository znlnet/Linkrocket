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
  const NetworkPanel({required this.request, required this.nodes, this.mobile = false, super.key});
  final NetworkCall request;
  final List<RocketNode> nodes;
  final bool mobile;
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
  int tab = 0;
  int filter = 0;
  int serial = 0;
  bool polling = false;
  bool dirty = false;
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
          final p = r['policy'] as Map;
          final book = r['preset'] as Map?;
          choices = Map<String, dynamic>.from(book?['choices'] as Map? ?? {});
          defaults = Map<String, dynamic>.from(book?['groups'] as Map? ?? {});
          bindings = Map<String, String>.from(p['groups'] as Map? ?? {});
          preset = (p['preset'] as String?)?.isNotEmpty == true ? p['preset'] as String : 'sr_cnip_ad';
          rules = [for (final it in p['rules'] as List? ?? []) Map<String, dynamic>.from(it as Map)];
          dirty = false;
        }
        loading = false;
        recording = r['recording'] == true;
        running = r['running'] == true;
        smart = r['smart'] == true;
        visits = (r['visits'] as List).cast<Map<String, dynamic>>();
        if (op == 'policy') error = null;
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
      dirty = true;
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
                            child: Text(
                              blocked
                                  ? '已拦截'
                                  : via.isEmpty
                                  ? '直连'
                                  : '节点 · $via',
                              textAlign: TextAlign.end,
                              overflow: TextOverflow.ellipsis,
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

  Widget policy(BuildContext c) {
    final option = choices[preset] as Map?;
    return Column(
      children: [
        Expanded(
          child: ListView(
            children: [
              if (!smart) Text('当前为全局代理。切换到智能分流后生效。', style: face(14, semi, accent(c))),
              if (option != null) ...[
                Text('分流方案', style: face(15, semi, ink(c))),
                DropdownButton<String>(
                  isExpanded: true,
                  key: const ValueKey('presets'),
                  value: preset,
                  onChanged: (v) => change(() => preset = v!),
                  items: [
                    for (final e in choices.entries)
                      DropdownMenuItem(
                        value: e.key,
                        child: Text((e.value as Map)['title'] as String, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                ),
                Text(
                  "Johnshall  ·  离线规则  ·  ${option['count']} 条  ·  未匹配时${option['final'] == 'direct' ? '直连' : '走当前节点'}",
                  style: face(13, semi, hint(c)),
                ),
                if (preset.startsWith('lazy'))
                  Text('按域名和 IP 分流。未启用请求头、网址正则和 ASN 匹配，不解密 HTTPS。', style: face(12, FontWeight.w400, hint(c))),
                if (preset == 'lazy_group')
                  ExpansionTile(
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
                                      DropdownMenuItem(
                                        value: node.id,
                                        child: Text('${node.name} · ${node.caption}', overflow: TextOverflow.ellipsis),
                                      ),
                                ],
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                Divider(height: 30, color: line(c)),
              ],
              Text('自定义规则', style: face(15, semi, ink(c))),
              const SizedBox(height: 5),
              Text('支持域名及其子域、IP 和 CIDR 网段。新规则排在前面，域名优先匹配，局域网 IP 保持直连。', style: face(13, FontWeight.w400, hint(c))),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: match,
                      onSubmitted: (_) => add(),
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: 'example.com',
                        border: OutlineInputBorder(),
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
          ),
        ),
        Divider(height: 20, color: line(c)),
        Row(
          children: [
            Expanded(
              child: Text(
                !dirty
                    ? '策略已保存'
                    : running && smart
                    ? '保存会重启代理'
                    : '有未保存的修改',
                style: face(12, semi, hint(c)),
              ),
            ),
            FilledButton(
              onPressed: !dirty || busy
                  ? null
                  : () => update('policy', {
                      'policy': {'preset': choices.isEmpty ? '' : preset, 'groups': bindings, 'rules': rules},
                    }),
              child: const Text('保存策略'),
            ),
          ],
        ),
      ],
    );
  }

  String binding(String key, String def) {
    final v = bindings[key] ?? def;
    return v == 'direct' || widget.nodes.any((n) => n.id == v) ? v : 'proxy';
  }

  @override
  Widget build(BuildContext c) => Dialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
    backgroundColor: paper(c),
    shape: shape(22),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680, maxHeight: 640),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 0, label: Text('连接日志')),
                      ButtonSegment(value: 1, label: Text('分流策略')),
                    ],
                    selected: {tab},
                    onSelectionChanged: (s) => setState(() {
                      tab = s.first;
                      if (tab == 0) query = '';
                    }),
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: busy ? null : () => Navigator.pop(c),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (error != null) Text(error!, style: const TextStyle(color: Color(0xffcf374d))),
            if (busy) const LinearProgressIndicator(),
            Expanded(
              child: loading
                  ? const Center(child: CircularProgressIndicator())
                  : AbsorbPointer(absorbing: busy, child: tab == 0 ? logs(c) : policy(c)),
            ),
          ],
        ),
      ),
    ),
  );
}
