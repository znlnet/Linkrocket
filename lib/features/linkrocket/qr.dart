import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

String decodeQrFile(Uint8List bytes) {
  if (bytes.length > 12 * 1024 * 1024) throw const FormatException('图片过大');
  final image = img.decodeImage(bytes);
  if (image == null || image.width * image.height > 24000000) throw const FormatException('无法识别');
  final raw = image.convert(numChannels: 4).getBytes(order: img.ChannelOrder.rgba);
  final bitmap = BinaryBitmap(HybridBinarizer(RGBLuminanceSource(image.width, image.height, raw.buffer.asInt32List())));
  return QRCodeReader().decode(bitmap).text;
}
