import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/linkrocket/nodes.dart';
import 'package:hiddify/features/linkrocket/qr.dart';
import 'package:hiddify/preview.dart';
import 'package:image/image.dart' as img;
import 'package:qr_flutter/qr_flutter.dart' as qr;

void main() {
  test('decodes a real QR PNG locally without a network call', () {
    const contents = 'https://example.invalid/subscription';
    final code = qr.QrImage(qr.QrCode.fromData(data: contents, errorCorrectLevel: qr.QrErrorCorrectLevel.M));
    const scale = 6;
    final n = code.moduleCount;
    final image = img.Image(width: (n + 8) * scale, height: (n + 8) * scale);
    img.fill(image, color: img.ColorRgb8(255, 255, 255));
    for (int y = 0; y < n; y++) {
      for (int x = 0; x < n; x++) {
        if (!code.isDark(y, x)) continue;
        final left = (x + 4) * scale;
        final top = (y + 4) * scale;
        img.fillRect(
          image,
          x1: left,
          y1: top,
          x2: left + scale - 1,
          y2: top + scale - 1,
          color: img.ColorRgb8(0, 0, 0),
        );
      }
    }
    expect(decodeQrFile(Uint8List.fromList(img.encodePng(image))), contents);
    expect(() => decodeQrFile(Uint8List(8)), throwsFormatException);
  });
  test('transport-specific settings and reserved characters survive serialization', () {
    final v = {
      '名称': 'A #1',
      '地址': '2001:db8::1',
      '端口': '443',
      'UUID': '00000000-0000-4000-8000-000000000001',
      'SNI': 'example.invalid',
      '路径': '/a?b=3&c=4',
      'Host': 'example.invalid',
      '服务名': 'foo',
    };
    final a = Uri.parse(manualUri(v, 'tls', 'ws', true));
    expect(a.queryParameters['path'], v['路径']);
    expect(a.queryParameters.containsKey('flow'), false);
    expect(a.host, '2001:db8::1');
    expect(Uri.parse(manualUri(v, 'tls', 'grpc', true)).queryParameters['serviceName'], 'foo');
    expect(() => manualUri(v, 'reality', 'tcp', true), throwsFormatException);
  });
  testWidgets('mobile settings, manual entry validation and remove source', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(375, 780);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    Future<void> tick() async {
      await t.pump();
      await t.pump(const Duration(milliseconds: 550));
    }

    await t.pumpWidget(const Demo());
    await tick();
    await t.tap(find.text('设置'));
    await tick();
    await t.tap(find.text('深色'));
    await tick();
    expect(find.text('节点来源'), findsOneWidget);
    await t.tap(find.byTooltip('移除来源').first);
    await tick();
    await t.tap(find.text('移除'));
    await tick();
    expect(find.text('未连接'), findsOneWidget);
    await t.tap(find.byTooltip('添加节点'));
    await tick();
    await t.tap(find.text('手动添加'));
    await tick();
    final add = find.text('导入节点');
    await t.ensureVisible(add);
    await tick();
    await t.tap(add);
    await tick();
    expect(find.text('请检查服务器地址和端口'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    await tick();
  });
}
