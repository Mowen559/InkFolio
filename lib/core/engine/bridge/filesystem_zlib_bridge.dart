import 'dart:convert';
import 'dart:io';
import 'package:flutter_js/flutter_js.dart';
import '../../network/response_charset_decoder.dart';
import 'js_code_sanitizer.dart';

/// 注册原生 Zlib/Gzip 压缩解压与字符集解码通道（供 `java.util.zip.*`、`java.lang.String` 垫片调用）
class FilesystemZlibBridge {
  FilesystemZlibBridge._();

  static void registerChannels(
    JavascriptRuntime jsRuntime, {
    required bool Function() isDisposed,
  }) {
    jsRuntime.onMessage('__native_zlibInflate', (dynamic args) {
      if (isDisposed()) return '';
      try {
        final map = JsCodeSanitizer.safeMap(args);
        final rawB64 = map?['data']?.toString().trim() ?? '';
        if (rawB64.isEmpty) return '';
        final mode = map?['mode']?.toString().toLowerCase() ?? 'auto';
        final rawBytes = base64Decode(rawB64);
        List<int> decoded;
        if (mode == 'gzip' || (mode == 'auto' && rawBytes.length >= 2 && rawBytes[0] == 0x1F && rawBytes[1] == 0x8B)) {
          decoded = gzip.decode(rawBytes);
        } else if (mode == 'nowrap') {
          decoded = ZLibDecoder(raw: true).convert(rawBytes);
        } else {
          try {
            decoded = zlib.decode(rawBytes);
          } catch (_) {
            decoded = ZLibDecoder(raw: true).convert(rawBytes);
          }
        }
        return base64Encode(decoded);
      } catch (_) {
        return '';
      }
    });

    jsRuntime.onMessage('__native_zlibDeflate', (dynamic args) {
      if (isDisposed()) return '';
      try {
        final map = JsCodeSanitizer.safeMap(args);
        final rawB64 = map?['data']?.toString().trim() ?? '';
        final rawBytes = rawB64.isEmpty ? const <int>[] : base64Decode(rawB64);
        final mode = map?['mode']?.toString().toLowerCase() ?? 'gzip';
        final List<int> encoded = switch (mode) {
          'gzip' => gzip.encode(rawBytes),
          'nowrap' => ZLibEncoder(raw: true).convert(rawBytes),
          _ => zlib.encode(rawBytes),
        };
        return base64Encode(encoded);
      } catch (_) {
        return '';
      }
    });

    jsRuntime.onMessage('__native_decode_charset', (dynamic args) {
      if (isDisposed()) return '';
      try {
        final map = JsCodeSanitizer.safeMap(args);
        final rawB64 = map?['data']?.toString().trim() ?? '';
        if (rawB64.isEmpty) return '';
        final charset = map?['charset']?.toString().trim();
        return ResponseCharsetDecoder.decodeBytes(base64Decode(rawB64), explicitCharset: charset);
      } catch (_) {
        return '';
      }
    });
  }
}
