import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:flutter/services.dart';
import 'package:hiddify/hiddifycore/generated/v2/config/route_rule.pb.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

final mobileRouting = StateProvider<MobileRouting?>((ref) => null);
final mobileRecording = StateProvider<bool>((ref) => false);
const routingKey = 'linkrocket.routing.v1';
const _root = 'assets/linkrocket_rules/';

class MobileRouting {
  MobileRouting(this.policy, this.choices, this.groups, this.rules);
  final Map<String, dynamic> policy;
  final Map<String, dynamic> choices;
  final Map<String, dynamic> groups;
  final List<Rule> rules;

  static Future<MobileRouting> load(Map<String, dynamic> input) async {
    final meta = jsonDecode(await rootBundle.loadString('${_root}index.json')) as Map<String, dynamic>;
    final choices = meta['profiles'] as Map<String, dynamic>;
    final groups = meta['groups'] as Map<String, dynamic>;
    final id = input['preset'] as String? ?? 'sr_cnip_ad';
    if (!choices.containsKey(id)) throw const FormatException('请选择分流方案');
    final row = choices[id] as Map;
    final direct = row['final'] == 'direct';
    Future<List<int>> asset(String name) async {
      final data = await rootBundle.load('$_root$name.json.gz');
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }

    final bytes = await asset(id);
    final extra = input['enhanced'] == true ? await asset('enhanced') : null;
    final policy = <String, dynamic>{
      'preset': id,
      'enhanced': extra != null,
      'rules': input['rules'] ?? [],
      'groups': input['groups'] ?? <String, String>{},
    };
    final binary = await Isolate.run(() => compile(bytes, policy, groups, direct, extra));
    return MobileRouting(policy, choices, groups, RouteRule.fromBuffer(binary).rules);
  }

  static List<int> compile(
    List<int> bytes,
    Map<String, dynamic> policy,
    Map<String, dynamic> groups,
    bool direct,
    List<int>? extra,
  ) {
    final rules = <Rule>[];
    void add(Rule rule) {
      rule.enabled = true;
      rule.name = 'Linkrocket ${rules.length + 1}';
      rule.listOrder = rules.length + 1;
      rules.add(rule);
    }

    final custom = policy['rules'] as List;
    if (custom.length > 200) throw const FormatException('最多保存 200 条分流规则');
    final seen = <String>{};
    for (final raw in custom) {
      final r = raw as Map;
      final item = (r['match'] as String)
          .trim()
          .toLowerCase()
          .replaceFirst(RegExp(r'^\*\.'), '')
          .replaceFirst(RegExp(r'\.$'), '');
      final route = r['direct'] == true ? Outbound.direct : Outbound.proxy;
      final parts = item.split('/');
      final addr = InternetAddress.tryParse(parts.first);
      if (!seen.add(item)) throw const FormatException('自定义规则重复');
      if (addr != null && !item.contains('%')) {
        final max = addr.type == InternetAddressType.IPv4 ? 32 : 128;
        final width = parts.length == 1 ? max : int.tryParse(parts.last);
        if (parts.length > 2 || width == null || width < 0 || width > max) throw const FormatException('请检查网段长度');
        add(Rule(outbound: route, ipCidrs: ['${addr.address}/$width']));
      } else {
        if (item.length > 253 ||
            RegExp(r'^[0-9.]+$').hasMatch(item) ||
            item
                .split('.')
                .any(
                  (s) =>
                      s.isEmpty ||
                      s.length > 63 ||
                      s.startsWith('-') ||
                      s.endsWith('-') ||
                      !RegExp('^[a-z0-9-]+\$').hasMatch(s),
                )) {
          throw const FormatException('请输入域名、IP 或 CIDR 网段');
        }
        add(Rule(outbound: route, domainSuffixes: [item]));
      }
    }
    final active = policy['groups'] as Map;
    final blocks = jsonDecode(utf8.decode(gzip.decode(bytes))) as List;
    if (extra != null) {
      blocks.addAll(jsonDecode(utf8.decode(gzip.decode(extra))) as List);
    }
    for (final b in blocks.cast<Map>()) {
      final dest = b['dest'] as String;
      final action = groups.containsKey(dest) ? (active[dest] ?? groups[dest]) : dest;
      final rule = Rule(
        outbound: switch (action) {
          'direct' => Outbound.direct,
          'reject' => Outbound.block,
          _ => Outbound.proxy,
        },
      );
      for (final v in (b['values'] as List).cast<String>()) {
        if (v == 'geoip:cn') {
          rule.ruleSets.add('https://cdn.jsdelivr.net/gh/hiddify/hiddify-geo@rule-set/country/geoip-cn.srs');
        } else if (b['kind'] == 'ip') {
          rule.ipCidrs.add(v);
        } else if (v.startsWith('domain:')) {
          rule.domainSuffixes.add(v.substring(7));
        } else if (v.startsWith('keyword:')) {
          rule.domainKeywords.add(v.substring(8));
        } else if (v.startsWith('full:')) {
          rule.domains.add(v.substring(5));
        } else if (v.startsWith('regexp:')) {
          rule.domainRegexes.add(v.substring(7));
        } else {
          throw const FormatException('策略数据不完整');
        }
      }
      add(rule);
    }
    if (direct) add(Rule(outbound: Outbound.direct, portRanges: ['1:65535']));
    return RouteRule(rules: rules).writeToBuffer();
  }

  Iterable<Rule> merge(Iterable<Rule> current) {
    final kept = current.where((r) => r.name != 'builtin:bypassRegion').toList();
    return [for (var i = 0; i < kept.length; i++) kept[i].deepCopy()..listOrder = 0, ...rules];
  }
}

// Parse only explicit outbound events from the native core; do not infer a
// successful connection from the chosen mode or persist raw lines here.
class MobileVisits {
  static final entries = <Map<String, dynamic>>[];
  static final _line = RegExp(
    r'outbound/([a-zA-Z0-9_-]+)\[([^\]]{1,120})\]: outbound (?:packet )?connection to (\[[0-9a-fA-F:]+\]|[A-Za-z0-9.-]+):\d+',
  );
  static void accept(String line) {
    final m = _line.firstMatch(line);
    if (m == null) return;
    final host = m[3]!;
    if (host.length > 253) return;
    final tag = m[2]!;
    final safe = RegExp(r'[@:/=]|[a-zA-Z0-9_-]{24,}|[a-zA-Z0-9_-]+\.[a-zA-Z]{2,}').hasMatch(tag) ? '代理' : tag;
    entries.insert(0, {
      'host': host,
      'via': m[1] == 'direct' ? '' : safe,
      'blocked': false,
      'at': DateTime.now().millisecondsSinceEpoch,
    });
    if (entries.length > 300) entries.removeLast();
  }
}
