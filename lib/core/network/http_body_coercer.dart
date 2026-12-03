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
}
