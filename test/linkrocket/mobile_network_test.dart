import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/linkrocket/mobile_network.dart';
import 'package:hiddify/hiddifycore/generated/v2/config/route_rule.pb.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'offline presets compile for native core with custom rules',
    () async {
      final initial = await MobileRouting.load({});
      expect(initial.choices.length, 14);
      expect(initial.policy['enhanced'], isFalse);
      expect(initial.groups.length, 17);
      for (final name in initial.choices.keys) {
        for (final enhanced in [false, true]) {
          final chosen = await MobileRouting.load({
            'enhanced': enhanced,
            'preset': name,
            'groups': {'AI': 'direct'},
            'rules': [
              {'match': 'manual.invalid', 'direct': true},
              {'match': '192.0.2.0/24', 'direct': false},
            ],
          });
          final rules = chosen.merge([
            Rule(name: 'builtin:bypassLan', enabled: true),
            Rule(name: 'builtin:bypassRegion', enabled: true),
          ]).toList();
          expect(rules.first.name, 'builtin:bypassLan');
          expect(rules[1].domainSuffixes.single, 'manual.invalid');
          expect(rules[2].ipCidrs.single, '192.0.2.0/24');
          expect(rules.any((r) => r.name == 'builtin:bypassRegion'), isFalse);
          expect(rules.every((r) => r.enabled), isTrue);
          if (name == 'sr_cnip') {
            expect(
              rules.expand((r) => r.ruleSets),
              contains('https://cdn.jsdelivr.net/gh/hiddify/hiddify-geo@rule-set/country/geoip-cn.srs'),
            );
          }
          if (name == 'lazy_group') expect(rules[3].outbound, Outbound.direct);
          if (name == 'sr_cnip_ad') expect(rules.any((r) => r.outbound == Outbound.block), isTrue);
          expect(chosen.policy['enhanced'], enhanced);
          final direct = (chosen.choices[name] as Map)['final'] == 'direct';
          if (direct) expect(rules.last.portRanges.single, '1:65535');
          if (enhanced) {
            final end = rules.length - (direct ? 1 : 0);
            final cn = rules[end - 2];
            final gfw = rules[end - 1];
            expect(cn.outbound, Outbound.direct);
            expect(cn.domainSuffixes.length + cn.domains.length + cn.domainRegexes.length, 108097);
            expect(cn.domainRegexes, hasLength(3));
            expect(cn.domains, hasLength(44));
            expect(gfw.outbound, Outbound.proxy);
            expect(gfw.domainSuffixes, hasLength(4537));
          }
          final payload = utf8.encode(jsonEncode(RouteRule(rules: rules).toProto3Json()));
          expect(payload.length, lessThan(4 * 1024 * 1024), reason: name);
        }
      }
      await expectLater(MobileRouting.load({'preset': 'bad'}), throwsFormatException);
      await expectLater(
        MobileRouting.load({
          'rules': [
            {'match': 'https://example.invalid/test'},
          ],
        }),
        throwsFormatException,
      );
    },
    skip: File('assets/linkrocket_rules/index.json').existsSync() ? false : 'Run python3 tool/prepare_routing.py first',
    timeout: const Timeout(Duration(minutes: 2)),
  );
  test('mobile outbound events are bounded, raw URLs and tags are excluded', () {
    MobileVisits.entries.clear();
    MobileVisits.accept('outbound/direct[direct]: outbound connection to safe.invalid:443');
    MobileVisits.accept('outbound/vless[Tokyo]: outbound packet connection to [2001:db8::1]:443');
    MobileVisits.accept('outbound/vless[user@private.invalid]: outbound connection to test.invalid:443');
    MobileVisits.accept('https://private.invalid/secret');
    expect(MobileVisits.entries.length, 3);
    expect(MobileVisits.entries[1]['via'], 'Tokyo');
    expect(MobileVisits.entries[2]['via'], '');
    expect(jsonEncode(MobileVisits.entries), isNot(contains('private')));
    for (int i = 0; i < 305; i++) {
      MobileVisits.accept('outbound/direct[direct]: outbound connection to safe.invalid:443');
    }
    expect(MobileVisits.entries.length, 300);
  });
}
