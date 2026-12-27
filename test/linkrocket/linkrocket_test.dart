import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/linkrocket/nodes.dart';
import 'package:hiddify/preview.dart';

void main() {
  test('real link parsing and import validation', () {
    final u = manualUri(
      {
        '名称': '日本 · 东京 01',
        '地址': 'example.invalid',
        '端口': '443',
        'UUID': '00000000-0000-4000-8000-000000000001',
        '公钥': 'sample',
        'SNI': 'example.invalid',
        'Short ID': 'a0',
      },
      'reality',
      'tcp',
      true,
    );
    final url = Uri.parse(parseImport(u).text);
    expect(url.scheme, 'vless');
    expect(url.host, 'example.invalid');
    expect(url.queryParameters['flow'], 'xtls-rprx-vision');
    expect(Uri.decodeComponent(url.fragment), '日本 · 东京 01');
    expect(parseImport(' $u\n$u ').text.split('\n').length, 2);
    expect(parseImport('https://example.invalid/sub', hours: 0).interval, 0);
    for (final invalid in ['http://example.invalid', 'https://a@b', 'vless://n@host:0', 'vless://host:44', 'foo', '']) {
      expect(() => parseImport(invalid), throwsFormatException);
    }
    expect(() => manualUri({}, 'reality', 'tcp', true), throwsFormatException);
  });
  test('offline index excludes routes and credentials, names remain distinct across subscriptions', () {
    final raw = jsonEncode({
      'outbounds': [
        {'tag': 'select', 'type': 'selector'},
        {'tag': '日本', 'type': 'vless', 'uuid': 'never-export', 'server': 'example.invalid'},
        {'type': 'direct', 'tag': 'lan'},
        {'type': 'vless', 'tag': '日本'},
      ],
    });
    final a = indexProfile('a', 'Personal', raw).single;
    final b = indexProfile('b', '', raw).single;
    expect(a.id, isNot(contains('never-export')));
    expect(a.country, 'jp');
    expect(a.id, isNot(b.id));
    expect(filterNodes([a, b], {a.id}, 1, '', 0).single, a);
    expect(filterNodes([a, b], {}, 2, 'JP', 0).single, b);
    expect(filterNodes([a, b], {}, 3, 'personal', 0).single, a);
    expect(indexProfile('p', 'n', 'malformed'), isEmpty);
  });
  for (final screen in [const Size(360, 740), const Size(390, 844), const Size(1080, 820)]) {
    testWidgets('dashboard, search, favorites and add $screen', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = screen;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      Future<void> tick() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      await tester.pumpWidget(const Demo());
      await tick();
      expect(find.text('已连接'), findsOneWidget);
      await tester.tap(find.byTooltip('深色模式'));
      await tick();
      expect(find.byTooltip('浅色模式'), findsOneWidget);
      await tester.tap(find.text('全局代理'));
      await tick();
      await tester.tap(find.bySemanticsLabel('断开连接').first);
      await tick();
      expect(find.text('未连接'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('连接').first);
      await tick();
      expect(find.text('连接中'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('已连接'), findsOneWidget);
      if (screen.width < 790) {
        await tester.tap(find.text('节点'));
        await tick();
      }
      await tester.tap(find.byTooltip('收藏节点').first);
      await tick();
      await tester.tap(find.text('收藏'));
      await tick();
      expect(find.byTooltip('取消收藏'), findsOneWidget);
      await tester.tap(find.text('全部'));
      await tick();
      await tester.enterText(find.byType(TextField).first, '英国');
      await tick();
      expect(find.text('英国 · 伦敦 01'), findsOneWidget);
      await tester.tap(find.byTooltip('添加节点').first);
      await tick();
      await tester.tap(find.text('添加订阅'));
      await tick();
      await tester.enterText(find.byType(TextField).last, 'https://example.invalid/sub');
      await tester.tap(find.text('添加订阅').last);
      await tick();
      expect(find.text('示例 · 日本 1'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    });
  }
}
