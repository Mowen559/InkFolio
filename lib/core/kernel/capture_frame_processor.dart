import 'dart:typed_data';
import 'package:image/image.dart' as img;

/// Isolate 友好的抓帧缩放压缩函数（复用 `pubspec.lock` 已有 `package:image` 4.3.0）
///
/// 返回 `{ 'bytes': Uint8List, 'mimeType': String, 'width': int, 'height': int, 'resized': bool }`；
/// 若图像无法解码则原样返回 `{ 'bytes': inputBytes, 'mimeType': format, 'width': 0, 'height': 0, 'resized': false }`。
Map<String, dynamic> downscaleCapturedFrame(Map<String, dynamic> args) {
  final raw = args['bytes'] as Uint8List;
  final requestedFormat = (args['format'] as String?)?.trim().toLowerCase() ?? 'image/jpeg';
  final maxWidth = ((args['maxWidth'] as int?) ?? 960).clamp(160, 1920);
  final quality = ((args['quality'] as int?) ?? 80).clamp(30, 95);
  final maxBytes = (args['maxBytes'] as int?) ?? (1024 * 1024);

  final decoded = img.decodeImage(raw);
  if (decoded == null) {
    return {
      'bytes': raw,
      'mimeType': requestedFormat,
      'width': 0,
      'height': 0,
      'resized': false,
    };
  }

  var working = decoded;
  var resized = false;
  if (working.width > maxWidth) {
    working = img.copyResize(working, width: maxWidth);
    resized = true;
  }

  Uint8List encode(img.Image image, String fmt, int q) => fmt == 'image/png'
      ? Uint8List.fromList(img.encodePng(image))
      : Uint8List.fromList(img.encodeJpg(image, quality: q));

  var outMime = requestedFormat;
  var outBytes = encode(working, outMime, quality);

  // 若仍超过 1MB（例如 4K 高细节图或 PNG 体积过大），回落至 640px JPEG q=65
  if (outBytes.length > maxBytes) {
    outMime = 'image/jpeg';
    if (working.width > 640) {
      working = img.copyResize(working, width: 640);
      resized = true;
    }
    outBytes = encode(working, outMime, 65);
  }

  return {
    'bytes': outBytes,
    'mimeType': outMime,
    'width': working.width,
    'height': working.height,
    'resized': resized,
  };
}
