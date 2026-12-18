import 'dart:convert';
import 'dart:typed_data';

/// 跨 Isolate HTTP 请求体字节还原器（防止 JSON RPC 将 Uint8List 退化为 List<dynamic>）
class HttpBodyCoercer {
  HttpBodyCoercer._();

  static Uint8List? coerce(dynamic body, {String? bodyBase64}) {
    final b64 = bodyBase64?.trim() ?? '';
    if (b64.isNotEmpty) {
      try {
        return base64Decode(b64);
      } catch (_) {}
    }
    if (body is Uint8List) return body;
    if (body is List && body.isNotEmpty) {
      final out = Uint8List(body.length);
      for (var i = 0; i < body.length; i++) {
        final item = body[i];
        if (item is! int || item < 0 || item > 255) return null;
        out[i] = item;
      }
      return out;
    }
    return null;
  }

  static const List<int> _hexDigitCodes = [
    48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 97, 98, 99, 100, 101, 102,
  ];

  /// 查表法将字节列表高速编码为小写十六进制字符串（避免千万级 String 碎片分配）
  static String bytesToHex(List<int> bytes) {
    final len = bytes.length;
    if (len == 0) return '';
    final out = Uint8List(len * 2);
    for (var i = 0; i < len; i++) {
      final b = bytes[i] & 0xff;
      out[i * 2] = _hexDigitCodes[b >> 4];
      out[i * 2 + 1] = _hexDigitCodes[b & 0x0f];
    }
    return String.fromCharCodes(out);
  }

  /// 将字节列表直接按 Base64 编码，减少大体积二进制跨 Isolate 传输体积与编解码开销
  static String bytesToBase64(List<int> bytes) {
    if (bytes.isEmpty) return '';
    return base64Encode(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
  }
}
