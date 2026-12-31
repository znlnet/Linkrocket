part of 'dashboard.dart';

class _Applications extends StatefulWidget {
  const _Applications(this.request);
  final NetworkCall request;
  @override
  State<_Applications> createState() => _ApplicationsState();
}

class _ApplicationsState extends State<_Applications> {
  List<Map> apps = [];
  Set<String> chosen = {};
  String query = '';
  String? error;
  bool loading = true;
  bool saving = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final result = await widget.request({'op': 'applications'});
      if (!mounted) return;
      final selected = (result['selected'] as List? ?? []).cast<String>().toSet();
      apps = (result['items'] as List? ?? []).cast<Map>();
      chosen = {
        for (final app in apps)
          if (selected.contains(app['id'])) app['id'] as String,
      };
      apps = [...apps.where((a) => chosen.contains(a['id'])), ...apps.where((a) => !chosen.contains(a['id']))];
    } catch (_) {
      error = '无法读取本机应用，请重新打开列表。';
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> save() async {
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.request({'op': 'setApplications', 'applications': chosen.toList()});
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          error = e is FormatException ? e.message : '保存未完成，请检查连接状态。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext c) {
    final filtered = apps.where((a) => (a['name'] as String).toLowerCase().contains(query)).toList();
    return PopScope(
      canPop: !saving,
      child: _panel(c, '代理软件列表', [
        Text('智能分流时，选中的应用优先走当前节点，保留局域网直连和方案中的广告拦截。其余应用按原规则分流。', style: face(14, semi, ink(c))),
        const SizedBox(height: 8),
        Text(
          '仅对进入本机代理且能识别来源的新连接生效。勾选应用不会接管它自行发出的 TCP 或 UDP 流量。保存会重启正在运行的智能分流。',
          style: face(12, FontWeight.w400, hint(c)),
        ),
        const SizedBox(height: 14),
        TextField(
          onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
          decoration: InputDecoration(
            filled: true,
            fillColor: tint(c),
            prefixIcon: const Icon(Icons.search),
            hintText: '搜索已安装的应用',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
          ),
        ),
        SizedBox(
          height: MediaQuery.sizeOf(c).height.clamp(360, 920) * .35,
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : filtered.isEmpty
              ? const Center(child: Text('未找到应用'))
              : ListView.builder(
                  itemCount: filtered.length,
                  itemBuilder: (c, i) {
                    final app = filtered[i];
                    final id = app['id'] as String;
                    return CheckboxListTile(
                      key: ValueKey(id),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(app['name'] as String, style: face(15, semi, ink(c))),
                      subtitle: Text(app['scope'] as String, style: face(12, FontWeight.w400, hint(c))),
                      value: chosen.contains(id),
                      onChanged: saving
                          ? null
                          : (v) => setState(() {
                              if (v == true) {
                                chosen.add(id);
                              } else {
                                chosen.remove(id);
                              }
                            }),
                    );
                  },
                ),
        ),
        if (error != null) Text(error!, style: face(13, semi, Theme.of(c).colorScheme.error)),
        Divider(color: line(c)),
        Row(
          children: [
            Text('已选 ${chosen.length} 个', style: face(14, semi, hint(c))),
            TextButton(
              onPressed: saving || chosen.isEmpty ? null : () => setState(chosen.clear),
              child: const Text('清空'),
            ),
            const Spacer(),
            FilledButton(
              onPressed: loading || saving || apps.isEmpty ? null : save,
              child: Text(saving ? '保存中…' : '保存列表'),
            ),
          ],
        ),
      ], busy: saving),
    );
  }
}
