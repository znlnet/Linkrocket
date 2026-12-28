part of 'dashboard.dart';

// Scheme IDs come from the same locked manifest on desktop and mobile.
// Do not rely on the iteration order of an encoded map for the chooser.
const _presetOrder = [
  'sr_cnip_ad',
  'sr_top500_whitelist_ad',
  'sr_top500_banlist_ad',
  'lazy_group',
  'sr_cnip',
  'sr_top500_whitelist',
  'sr_top500_banlist',
  'lazy',
  'sr_direct_banad',
  'sr_proxy_banad',
  'sr_backcn_ad',
  'sr_backcn',
  'sr_ad_only',
  'sr_adb',
];

(IconData, Color) _schemeIcon(BuildContext c, String id) => switch (id) {
  'sr_top500_whitelist' || 'sr_top500_whitelist_ad' || 'sr_direct_banad' => (Icons.verified_user_outlined, ok(c)),
  'sr_top500_banlist' ||
  'sr_top500_banlist_ad' ||
  'sr_adb' => (Icons.filter_alt_outlined, night(c) ? const Color(0xffffb779) : const Color(0xffb95a13)),
  'sr_backcn' || 'sr_backcn_ad' => (Icons.home_outlined, night(c) ? const Color(0xfffd99bd) : const Color(0xffc2356d)),
  'lazy' || 'lazy_group' => (Icons.layers_outlined, night(c) ? const Color(0xff84bbff) : const Color(0xff226ed0)),
  'sr_ad_only' => (Icons.shield_outlined, ok(c)),
  'sr_proxy_banad' => (Icons.language_rounded, accent(c)),
  _ => (Icons.alt_route_rounded, accent(c)),
};

class _PresetPicker extends StatelessWidget {
  const _PresetPicker({
    required this.choices,
    required this.selected,
    required this.enhanced,
    required this.onEnhance,
    required this.saved,
    required this.filter,
    required this.onFilter,
    required this.onSelect,
  });

  final Map<String, dynamic> choices;
  final String selected;
  final bool enhanced;
  final ValueChanged<bool>? onEnhance;
  final String saved;
  final int filter;
  final ValueChanged<int> onFilter;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext c) {
    final ordered = {saved, ..._presetOrder, ...choices.keys}.where(choices.containsKey);
    final ids = ordered.where((id) {
      final option = choices[id] as Map;
      return switch (filter) {
        1 => option['final'] == 'direct',
        2 => option['final'] == 'proxy',
        3 => (option['title'] as String).contains('去广告'),
        _ => true,
      };
    }).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final (index, name) in ['全部 ${choices.length}', '默认直连', '默认代理', '去广告'].indexed)
                    Semantics(
                      selected: filter == index,
                      child: TextButton(
                        onPressed: () => onFilter(index),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(38, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: shape(10),
                          backgroundColor: filter == index ? tint(c) : Colors.transparent,
                          foregroundColor: filter == index ? accent(c) : hint(c),
                        ),
                        child: Text(name, style: const TextStyle(fontSize: 13, fontWeight: semi)),
                      ),
                    ),
                ],
              ),
            ),
            if (MediaQuery.sizeOf(c).width >= 680) Text('未命中规则时按默认方式连接', style: face(12, FontWeight.w400, hint(c))),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: ids.isEmpty
              ? Center(child: Text('此分类没有可用的方案', style: face(14, semi, hint(c))))
              : LayoutBuilder(
                  builder: (c, bounds) {
                    final count = bounds.maxWidth >= 600 && MediaQuery.textScalerOf(c).scale(14) < 18 ? 2 : 1;
                    final header = onEnhance != null ? 1 : 0;
                    return ListView.separated(
                      key: ValueKey(filter),
                      padding: const EdgeInsets.only(top: 2, bottom: 4),
                      itemCount: header + (ids.length / count).ceil(),
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (c, row) {
                        if (row < header) {
                          return Material(
                            color: enhanced ? tint(c) : paper(c),
                            shape: shape(16).copyWith(side: BorderSide(color: enhanced ? accent(c) : line(c))),
                            clipBehavior: Clip.antiAlias,
                            child: SwitchListTile.adaptive(
                              key: const ValueKey('enhanced-routing'),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                              title: Text('增强分流', style: face(15, semi, ink(c))),
                              subtitle: Text(
                                '原规则未命中时，国内清单直连，GFW 清单走节点。其余流量和去广告沿用原方案。\nLoyalsoldier · 离线清单',
                                style: face(12, FontWeight.w400, hint(c)),
                              ),
                              value: enhanced,
                              onChanged: onEnhance,
                            ),
                          );
                        }
                        final i = (row - header) * count;
                        if (count == 1) return card(c, ids[i]);
                        return IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: card(c, ids[i])),
                              const SizedBox(width: 10),
                              Expanded(child: i + 1 < ids.length ? card(c, ids[i + 1]) : const SizedBox.shrink()),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget card(BuildContext c, String id) {
    final option = choices[id] as Map;
    final title = option['title'] as String;
    final active = id == selected;
    final (icon, color) = _schemeIcon(c, id);
    final secondary = night(c) ? const Color(0xffb8b7cb) : const Color(0xff595b70);
    return Semantics(
      selected: active,
      button: true,
      child: Material(
        key: ValueKey('preset-$id'),
        clipBehavior: Clip.antiAlias,
        color: active ? accent(c).withValues(alpha: night(c) ? .13 : .055) : paper(c),
        shape: shape(16).copyWith(
          side: BorderSide(color: active ? accent(c) : line(c), width: active ? 1.6 : 1),
        ),
        child: InkWell(
          onTap: () => onSelect(id),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: .11),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(icon, size: 19, color: color),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text(title, style: face(15, semi, active ? accent(c) : ink(c)))),
                    const SizedBox(width: 6),
                    Icon(
                      active ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                      size: 20,
                      color: active ? accent(c) : hint(c).withValues(alpha: .45),
                    ),
                  ],
                ),
                const SizedBox(height: 9),
                Text(routingDescription(id), style: face(13, FontWeight.w400, secondary)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
