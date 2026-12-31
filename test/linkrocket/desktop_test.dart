import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/linkrocket/dashboard.dart';
import 'package:hiddify/features/linkrocket/nodes.dart';

void main() {
  test('original node labels keep flags, modifiers and joined emoji', () {
    const name = '🇭🇰 香港 🚀 👩🏽‍💻';
    const node = RocketNode('id', name, '', 'VLESS');
    expect(node.name, name);
    expect(node.country, 'hk');
    expect(indexProfile('id', '', '{"outbounds":[{"type":"vless","tag":"$name"}]}').single.name, name);
  });
  test('region aliases and numbered names', () {
    for (final pair in {
      'HK01': 'hk',
      'HK_US': 'hk',
      'US-02': 'us',
      'Tokyo': 'jp',
      '首尔 1': 'kr',
      '🇨🇦 Canada': 'ca',
      '伦敦': 'gb',
      'USA 03': 'us',
      'unknown': '',
      'business': '',
      '台灣': 'tw',
    }.entries) {
      expect(RocketNode('id', pair.key, '', 'VLESS').country, pair.value, reason: pair.key);
    }
  });
  for (final size in [const Size(400, 530), const Size(1080, 820)]) {
    testWidgets('logs, privacy, presets, custom routes and groups $size', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      var logging = false;
      var cleared = false;
      var policy = <String, dynamic>{'preset': '', 'groups': null, 'rules': null};
      Future<Map<String, dynamic>> request(Map<String, dynamic> r) async {
        if (r['op'] == 'record') logging = r['value'] as bool;
        if (r['op'] == 'clear') cleared = true;
        if (r['op'] == 'policy') policy = r['policy'] as Map<String, dynamic>;
        return {
          'visits': logging && !cleared
              ? [
                  for (final v in ['', 'Tokyo', 'blocked'])
                    {'blocked': v == 'blocked', 'host': 'test${v.length}.invalid', 'via': v, 'at': 10000},
                ]
              : [],
          'recording': logging,
          'smart': true,
          'running': true,
          'policy': policy,
          'preset': {
            'choices': {
              'sr_cnip_ad': {'title': '国内外划分 + 去广告', 'count': 61259, 'final': 'proxy'},
              'lazy_group': {'title': '懒人配置 · 策略组', 'count': 147401, 'final': 'proxy'},
            },
            'groups': {'AI': 'proxy', 'YOUTUBE': 'proxy'},
          },
        };
      }

      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NetworkPanel(
              request: request,
              mobile: size.width < 790,
              nodes: const [RocketNode('id', 'Tokyo', '', 'VLESS')],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('记录连接'), findsOneWidget);
      await tap(find.byType(Switch));
      expect(logging, isTrue);
      expect(find.text('直连'), findsOneWidget);
      expect(find.text('节点 · Tokyo'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'Tokyo');
      await t.pump();
      expect(find.text('直连'), findsNothing);
      await tap(find.text('清空'));
      expect(cleared, isTrue);
      await tap(find.text('分流策略'));
      expect(find.text('已保存'), findsOneWidget);
      await tap(find.byKey(const ValueKey('preset-lazy_group')));
      await tap(find.text('配置服务策略组'));
      expect(find.text('AI'), findsOneWidget);
      expect(find.text(size.width < 790 ? '分组可选择当前节点或直连' : '可指定节点，失效或移除后使用当前节点'), findsOneWidget);
      await tap(find.text('服务策略组'));
      await t.enterText(find.byType(TextField), 'example.invalid');
      if (size.width < 790) {
        await tap(find.text('分流策略'));
        await tap(find.text('保存策略'));
        expect(find.textContaining('有尚未添加的自定义规则'), findsOneWidget);
        expect(policy['rules'], isNull);
      } else {
        await tap(find.byTooltip('添加规则'));
      }
      await tap(find.text('保存策略'));
      expect(policy['preset'], 'lazy_group');
      expect((policy['rules'] as List).length, 1);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  for (final size in [const Size(360, 720), const Size(420, 530), const Size(1080, 820)]) {
    testWidgets('quick switch, filter, undo, retry and save $size', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      const white = 'sr_top500_whitelist_ad';
      const black = 'sr_top500_banlist_ad';
      var writes = 0;
      var policy = <String, dynamic>{
        'preset': white,
        'rules': [
          {'match': 'keep.invalid', 'direct': true},
        ],
        'groups': {'AI': 'direct'},
      };
      Future<Map<String, dynamic>> request(Map<String, dynamic> r) async {
        if (r['op'] == 'policy') {
          if (++writes == 1) throw const FormatException('未能保存策略');
          policy = r['policy'] as Map<String, dynamic>;
        }
        return {
          'visits': <Map<String, dynamic>>[],
          'smart': true,
          'running': true,
          'policy': policy,
          'preset': {
            'enhancedAvailable': true,
            'choices': {
              'sr_cnip': {'title': '国内外划分', 'count': 391, 'final': 'proxy'},
              white: {'title': '白名单 + 去广告', 'count': 61648, 'final': 'proxy'},
              black: {'title': '黑名单 + 去广告', 'count': 91160, 'final': 'direct'},
            },
          },
        };
      }

      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.tap(f);
        await t.pumpAndSettle();
      }

      Finder card(String id) => find.byKey(ValueKey('preset-$id'));
      await t.pumpWidget(
        MaterialApp(
          theme: size.width < 400 ? ThemeData.dark() : ThemeData.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) =>
                      NetworkPanel(request: request, nodes: const [], openPolicy: true, mobile: size.width < 400),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tap(find.text('打开'));
      expect(t.getTopLeft(card(white)).dy, lessThanOrEqualTo(t.getTopLeft(card(black)).dy));
      expect(find.textContaining('黑名单内的网站'), findsOneWidget);
      await tap(find.text('默认直连'));
      expect(card(black), findsOneWidget);
      expect(card(white), findsNothing);
      await tap(card(black));
      expect(find.text('保存会重启代理'), findsOneWidget);
      await tap(find.text('默认代理'));
      expect(card(black), findsNothing);
      await tap(card(white));
      expect(find.text('已保存'), findsOneWidget);
      await tap(find.text('去广告'));
      expect(card('sr_cnip'), findsNothing);
      await tap(card(black));
      await tap(find.byTooltip('关闭'));
      expect(writes, 0);
      await tap(find.text('打开'));
      await tap(find.text('增强分流'));
      await tap(card(black));
      await tap(find.text('保存策略'));
      expect(find.text('未能保存策略'), findsOneWidget);
      expect(policy['preset'], white);
      await tap(find.text('保存策略'));
      expect(find.byType(NetworkPanel), findsNothing);
      expect(policy['preset'], black);
      expect(policy['enhanced'], isTrue);
      expect((policy['rules'] as List).single, {'match': 'keep.invalid', 'direct': true});
      expect(policy['groups'], {'AI': 'direct'});
      expect(writes, 2);
    });
  }
  for (final mobile in [false, true]) {
    testWidgets('rocket size, node navigation and explicit subscription reveal (mobile: $mobile)', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = mobile ? const Size(360, 740) : const Size(1080, 820);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      const node = RocketNode('id', 'HK01', 'fixture', 'VLESS');
      final finished = Completer<void>();
      var probes = 0;
      var savedApps = <String>[];
      var tcp = true;
      var udp = false;
      int reveals = 0;
      int checks = 0;
      final resize = <bool>[];
      Future<void> show({String mode = '', Phase phase = Phase.idle, bool smart = true}) => t.pumpWidget(
        MaterialApp(
          home: RocketView(
            phase: phase,
            systemProxy: mode,
            clientVersion: mobile ? null : '0.2.6',
            resizeWindow: mobile
                ? null
                : (compact) async {
                    resize.add(compact);
                    for (final w in compact ? [930, 790, 670, 540, 420] : [520, 680, 790, 940, 1080]) {
                      t.view.physicalSize = Size(w.toDouble(), 820);
                      await Future<void>.delayed(const Duration(milliseconds: 46));
                    }
                    return true;
                  },
            checkUpdate: mobile ? null : () => checks++,
            nodes: const [node],
            selected: node,
            stars: const {},
            down: 0,
            up: 0,
            when: null,
            smart: smart,
            routing: (preset: 'sr_top500_whitelist_ad', title: '白名单 + 去广告', customCount: 2, enhanced: false),
            theme: ThemeMode.light,
            sources: const [(id: 'id', name: 'fixture', remote: true, count: 1)],
            toggle: () {},
            choose: (_) {},
            favorite: (_) {},
            setSmart: (_) {},
            setTheme: (_) {},
            ping: () async {
              probes++;
              await finished.future;
            },
            add: (_) async => true,
            scan: () async => null,
            remove: (_) {},
            refresh: (_) {},
            mobileCamera: mobile,
            proxyWindow: mobile ? null : () {},
            proxyProtocols: mobile ? null : (tcp: tcp, udp: udp),
            network: (r) async {
              if (r['op'] == 'setTCP' || r['op'] == 'setUDP') {
                if (r['op'] == 'setTCP') {
                  tcp = r['value'] as bool;
                } else {
                  udp = r['value'] as bool;
                }
                return {'tcpProxy': tcp, 'udpProxy': udp};
              }
              if (r['op'] == 'activity') return {'policy': <String, dynamic>{}, 'visits': <Map<String, dynamic>>[]};
              if (r['op'] == 'applications') {
                return {
                  'items': [
                    {'id': 'a', 'name': 'Example Browser', 'scope': '应用程序'},
                  ],
                  'selected': savedApps,
                };
              }
              if (r['op'] == 'setApplications') {
                savedApps = r['applications'] as List<String>;
                return {};
              }
              expect(r['op'], 'address');
              reveals++;
              return {'address': 'https://example.invalid/private'};
            },
          ),
        ),
      );
      Future<void> probe() async {
        await t.tap(find.text('当前来源 · TCP 直连测速'));
        await t.pump(const Duration(seconds: 3));
        expect(probes, 1);
        expect(find.text('测速中…'), findsOneWidget);
        finished.complete();
        await t.pumpAndSettle();
        expect(find.text('测速中…'), findsNothing);
      }

      Future<void> checkNodeTabs() async {
        Finder tab(String label) => find.widgetWithText(TextButton, label);
        final size = t.getSize(tab('全部'));
        for (final label in ['收藏', '手动添加', '订阅']) {
          expect(t.getSize(tab(label)), size);
        }
        expect(find.byIcon(Icons.rss_feed_rounded), mobile ? findsNothing : findsOneWidget);
        for (final label in ['收藏', '手动添加', '订阅', '全部']) {
          await t.tap(tab(label));
          await t.pumpAndSettle();
          final visible = label == '全部' || label == '订阅';
          expect(find.byKey(ValueKey(node.id)), visible ? findsOneWidget : findsNothing);
          final style = t.widget<TextButton>(tab(label)).style!;
          expect(style.backgroundColor!.resolve({}), paper(t.element(tab(label))));
          expect(style.foregroundColor!.resolve({}), accent(t.element(tab(label))));
        }
      }

      await show(mode: 'held', phase: Phase.connected);
      await t.pump();
      final flight = find.byKey(const ValueKey('rocket-flight'));
      final power = find.byKey(const ValueKey('rocket-power'));
      expect(flight, findsOneWidget);
      final press = await t.startGesture(t.getCenter(flight));
      await t.pump(const Duration(milliseconds: 130));
      expect(power, findsOneWidget);
      expect(flight, findsNothing);
      await press.cancel();
      await t.pump(const Duration(milliseconds: 400));
      expect(flight, findsOneWidget);
      if (!mobile) {
        await show(mode: 'held', phase: Phase.connected);
        await t.pump();
        expect(find.text('暂停时保留系统代理'), findsOneWidget);
        expect(find.text('点击暂停后直连'), findsOneWidget);
        expect(find.bySemanticsLabel('暂停节点并直连'), findsOneWidget);
        expect(find.text('系统代理已启动'), findsOneWidget);
        await show(mode: 'paused');
        await t.pumpAndSettle();
        expect(find.text('已暂停 · 直连'), findsOneWidget);
        expect(find.text('直连时网站可见本机出口 IP'), findsOneWidget);
        expect(find.bySemanticsLabel('恢复节点代理'), findsOneWidget);
        expect(find.text('系统代理已启动'), findsNothing);
        expect(find.text('已暂停节点，流量直连'), findsOneWidget);
      }
      await show(smart: false);
      await t.pumpAndSettle();
      expect(power, findsOneWidget);
      expect(find.text('分流已暂停'), findsOneWidget);
      expect(find.textContaining('白名单内的网站'), findsNothing);
      await show();
      await t.pumpAndSettle();
      expect(find.text('白名单 + 去广告'), findsOneWidget);
      expect(find.text('自定义 2 条'), findsOneWidget);
      expect(find.textContaining('白名单内的网站'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('home-routing')));
      await t.pumpAndSettle();
      // No manifest (regional routing) should lead to the custom editor.
      expect(find.byTooltip('添加规则'), findsOneWidget);
      expect(find.text('记录连接'), findsNothing);
      await t.tap(find.byTooltip('关闭'));
      await t.pumpAndSettle();
      Future<void> tap(String tooltip) async {
        await t.tap(find.byTooltip(tooltip));
        await t.pumpAndSettle();
      }

      await t.pumpAndSettle();
      expect(t.getSize(find.byIcon(Icons.rocket_launch_rounded)), Size.square(mobile ? 24 : 29));
      if (mobile) {
        expect(find.byTooltip('收起节点列表'), findsNothing);
        expect(find.byTooltip('日志与策略'), findsOneWidget);
        // Tooltip covers only the inner Material, IconButton includes the hit padding.
        final button = find.ancestor(of: find.byTooltip('日志与策略'), matching: find.byType(IconButton));
        final rect = t.getRect(button);
        expect(rect.shortestSide, greaterThanOrEqualTo(48));
        await t.tapAt(rect.centerLeft + const Offset(1, 0));
        await t.pumpAndSettle();
        expect(find.text('记录连接'), findsOneWidget);
        Navigator.of(t.element(find.byType(NetworkPanel))).pop();
        await t.pumpAndSettle();
        await t.tap(find.text('节点'));
        await t.pumpAndSettle();
        expect(find.text('HK01'), findsOneWidget);
        await checkNodeTabs();
        await probe();
        await t.tap(find.text('设置'));
        await t.pumpAndSettle();
      } else {
        expect(find.text('HK01'), findsNWidgets(2));
        await checkNodeTabs();
        await probe();
        await tap('收起节点列表');
        expect(t.view.physicalSize.width, 420);
        expect(find.text('HK01'), findsOneWidget);
        expect(find.byTooltip('设置'), findsOneWidget);
        expect(find.text('首页'), findsNothing);
        expect(find.byTooltip('展开节点列表'), findsOneWidget);
        await tap('展开节点列表');
        expect(t.view.physicalSize.width, 1080);
        expect(resize, [true, false]);
        await tap('收起节点列表');
        await t.tap(find.text('HK01'));
        await t.pumpAndSettle();
        expect(resize, [true, false, true, false]);
        expect(find.text('HK01'), findsNWidgets(2));
        await tap('设置');
      }
      expect(checks, 0);
      if (mobile) {
        expect(find.text('检查更新'), findsNothing);
        expect(find.text('UDP 代理'), findsNothing);
      } else {
        await t.tap(find.text('UDP 代理'));
        await t.pumpAndSettle();
        expect((tcp, udp), (true, true));
        await t.tap(find.text('TCP 代理'));
        await t.pumpAndSettle();
        expect((tcp, udp), (false, true));
        expect(find.text('SOCKS5   127.0.0.1:17890'), findsOneWidget);
        expect(find.textContaining('Linkrocket 0.2.6'), findsOneWidget);
        await t.ensureVisible(find.text('检查更新'));
        await t.tap(find.text('检查更新'));
        await t.pumpAndSettle();
        expect(checks, 1);
        await t.ensureVisible(find.text('代理软件列表'));
        await t.tap(find.text('代理软件列表'));
        await t.pumpAndSettle();
        await t.tap(find.text('Example Browser'));
        await t.pumpAndSettle();
        await t.tap(find.text('保存列表'));
        await t.pumpAndSettle();
        expect(savedApps, ['a']);
      }
      await t.ensureVisible(find.byTooltip('订阅地址'));
      await tap('订阅地址');
      expect(reveals, 0);
      await t.tap(find.text('显示地址'));
      await t.pumpAndSettle();
      expect(reveals, 1);
      expect(find.text('https://example.invalid/private'), findsOneWidget);
      await t.tap(find.text('隐藏地址'));
      await t.pumpAndSettle();
      expect(find.text('https://example.invalid/private'), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
}
