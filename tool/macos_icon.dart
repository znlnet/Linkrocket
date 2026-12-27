// Build ICNS layout from the same Linkrocket artwork as the Windows app.
// macOS reserves space around the artwork, including on Retina displays.
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

void main() {
  final ico = File('windows/runner/resources/app_icon.ico').readAsBytesSync();
  final header = ByteData.sublistView(ico);
  final count = header.getUint16(4, Endian.little);
  img.Image? source;
  for (var i = 0; i < count; i++) {
    final off = 6 + i * 16;
    if (ico[off] != 0 || ico[off + 1] != 0) continue;
    final start = header.getUint32(off + 12, Endian.little);
    final length = header.getUint32(off + 8, Endian.little);
    source = img.decodePng(Uint8List.sublistView(ico, start, start + length));
    break;
  }
  if (source == null || source.width != 256 || source.height != 256) {
    throw StateError('Missing 256 px Linkrocket artwork');
  }
  Uint8List chunk(String type, List<int> data) {
    final bytes = Uint8List(8 + data.length)
      ..setAll(0, type.codeUnits)
      ..setAll(8, data);
    ByteData.sublistView(bytes).setUint32(4, bytes.length);
    return bytes;
  }

  const sizes = {
    'icp4': 16,
    'icp5': 32,
    'icp6': 64,
    'ic07': 128,
    'ic08': 256,
    'ic11': 32,
    'ic12': 64,
    'ic13': 256,
    'ic14': 512,
    'ic09': 512,
  };
  final parts = BytesBuilder();
  for (final entry in sizes.entries) {
    final side = entry.value;
    final inset = (side * .10).round();
    final size = side - 2 * inset;
    final canvas = img.Image(width: side, height: side, numChannels: 4);
    final mark = img.copyResize(
      source,
      width: size,
      height: size,
      interpolation: side >= 256 ? img.Interpolation.cubic : img.Interpolation.average,
    );
    img.compositeImage(canvas, mark, dstX: inset, dstY: inset);
    parts.add(chunk(entry.key, img.encodePng(canvas)));
  }
  File('portable/Linkrocket.icns').writeAsBytesSync(chunk('icns', parts.takeBytes()));
}
