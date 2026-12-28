part of 'dashboard.dart';

/// The saved selection, independent of whether smart routing is currently in use.
typedef RoutingSummary = ({String preset, String title, int customCount, bool enhanced});

String routingDescription(String preset) => switch (preset) {
  'sr_cnip' || 'sr_cnip_ad' || 'sr_ad_only' => '国内 IP 直连，其他请求默认走节点。',
  'sr_top500_whitelist' || 'sr_top500_whitelist_ad' => '白名单内的网站和国内 IP 直连，其余走节点。',
  'sr_top500_banlist' || 'sr_top500_banlist_ad' || 'sr_adb' => '黑名单内的网站和 IP 走节点，其余直连。',
  'sr_direct_banad' => '拦截广告，其他请求均直连。',
  'sr_proxy_banad' => '拦截广告，局域网直连，其余走节点。',
  'sr_backcn' || 'sr_backcn_ad' => '.cn 域名和国内 IP 走节点，其余直连。',
  'lazy' => '按网站和 IP 清单分流，未匹配时走节点。',
  'lazy_group' => '按服务分组和网站规则分流，未匹配时走节点。',
  'region' => '国内域名和国内 IP 直连，其余走节点。',
  _ => '点此查看分流规则和默认出口。',
};

class _RuleSummary extends StatelessWidget {
  const _RuleSummary({required this.selection, required this.smart, required this.paused, required this.onTap});

  final RoutingSummary selection;
  final bool smart;
  final bool paused;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext c) {
    final enabled = smart && !paused;
    final note = paused
        ? '节点已暂停，进入本机代理的请求会直连。'
        : !smart
        ? '全局代理下，局域网直连，其余走当前节点。'
        : selection.enhanced
        ? '原规则优先，国内清单直连，GFW 清单走节点，其余按原方案。'
        : routingDescription(selection.preset);
    final (icon, tone) = _schemeIcon(c, selection.preset);
    final color = enabled ? tone : hint(c);
    return Semantics(
      button: true,
      label: '分流规则',
      child: Material(
        key: const ValueKey('home-routing'),
        color: Color.alphaBlend(color.withValues(alpha: night(c) ? .07 : .035), paper(c)),
        shape: shape(14).copyWith(side: BorderSide(color: color.withValues(alpha: .19))),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(enabled ? icon : Icons.pause_circle_outline_rounded, size: 18, color: color),
                              const SizedBox(width: 6),
                              Flexible(child: Text(selection.title, style: face(14, semi, ink(c)))),
                            ],
                          ),
                          if (enabled && selection.enhanced) Text('增强分流', style: face(12, semi, color)),
                          if (!enabled || selection.customCount > 0)
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: color.withValues(alpha: .10),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                child: Text(
                                  enabled ? '自定义 ${selection.customCount} 条' : '分流已暂停',
                                  style: face(12, semi, color),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(note, style: face(13, FontWeight.w400, night(c) ? hint(c) : const Color(0xff595b70))),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, size: 19, color: hint(c)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
