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
      await tap(find.byKey(const ValueKey('presets')));
      await tap(find.text('懒人配置 · 策略组').last);
      await tap(find.text('服务策略组'));
      expect(find.text('AI'), findsOneWidget);
      expect(find.text(size.width < 790 ? '分组可选择当前节点或直连' : '可指定节点，失效或移除后使用当前节点'), findsOneWidget);
      await tap(find.text('服务策略组'));
      await t.enterText(find.byType(TextField), 'example.invalid');
      await tap(find.byTooltip('添加规则'));
      await tap(find.text('保存策略'));
      expect(policy['preset'], 'lazy_group');
      expect((policy['rules'] as List).length, 1);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  for (final mobile in [false, true]) {
    testWidgets('rocket size, node navigation and explicit subscription reveal (mobile: $mobile)', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = mobile ? const Size(360, 740) : const Size(1080, 820);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      const node = RocketNode('id', 'HK01', 'fixture', 'VLESS');
      int reveals = 0;
      int checks = 0;
      final resize = <bool>[];
      Future<void> show({String mode = '', Phase phase = Phase.idle}) => t.pumpWidget(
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
            smart: true,
            theme: ThemeMode.light,
            sources: const [(id: 'id', name: 'fixture', remote: true, count: 1)],
            toggle: () {},
            choose: (_) {},
            favorite: (_) {},
            setSmart: (_) {},
            setTheme: (_) {},
            ping: () {},
            add: (_) async => true,
            scan: () async => null,
            remove: (_) {},
            refresh: (_) {},
            mobileCamera: mobile,
            proxyWindow: mobile ? null : () {},
            network: (r) async {
              if (r['op'] == 'activity') return {'policy': <String, dynamic>{}, 'visits': <Map<String, dynamic>>[]};
              expect(r['op'], 'address');
              reveals++;
              return {'address': 'https://example.invalid/private'};
            },
          ),
        ),
      );
      if (!mobile) {
        await show(mode: 'held', phase: Phase.connected);
        await t.pump();
        expect(find.text('已保持系统代理，断开将直连'), findsOneWidget);
        expect(find.text('系统代理已启动'), findsOneWidget);
        await show(mode: 'paused');
        await t.pumpAndSettle();
        expect(find.text('已暂停 · 直连'), findsOneWidget);
        expect(find.text('系统代理已启动'), findsNothing);
        expect(find.text('已暂停节点，流量直连'), findsOneWidget);
      }
      await show();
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
        await t.tap(find.text('设置'));
        await t.pumpAndSettle();
      } else {
        expect(find.text('HK01'), findsNWidgets(2));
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
      } else {
        expect(find.textContaining('Linkrocket 0.2.6'), findsOneWidget);
        await t.tap(find.text('检查更新'));
        await t.pumpAndSettle();
        expect(checks, 1);
      }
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
