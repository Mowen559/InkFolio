import 'dart:convert';
import 'package:fast_gbk/fast_gbk.dart';

/// 跨平台响应字符集智能探测与安全解码器 (UTF-8 / GBK / GB2312 / GB18030)
///
/// 解码优先级：
/// 1. 显式声明字符集（海阔 URL `;get;gbk` 或 HTTP `Content-Type: charset=gbk`）；
/// 2. HTML 头部 `<meta charset="gbk">` / `<meta http-equiv="Content-Type" ...>` 嗅探；
/// 3. 严格 UTF-8 解码（零乱码即直接命中）；
/// 4. 非法 UTF-8 字节序列自动回退 GBK 全字库解码（彻底解决未声明编码的老旧中文站乱码）；
/// 5. 终极宽松 UTF-8 兜底，保证绝不抛异常。
class ResponseCharsetDecoder {
  ResponseCharsetDecoder._();

  static final RegExp _headerCharsetReg = RegExp(
    r'charset\s*=\s*["\x27]?([a-zA-Z0-9_\-]+)',
    caseSensitive: false,
  );

  static final RegExp _metaCharsetReg = RegExp(
    r'<meta[^>]+charset\s*=\s*["\x27]?\s*([a-zA-Z0-9_\-]+)',
    caseSensitive: false,
  );

  /// 判断字符集名称是否属于 GBK 家族
  static bool isGbkFamily(String? charset) {
    if (charset == null || charset.isEmpty) return false;
    final lower = charset.trim().toLowerCase().replaceAll('-', '').replaceAll('_', '');
    return lower == 'gbk' || lower == 'gb2312' || lower == 'gb18030' || lower == 'cp936';
  }

  /// 从 HTTP Content-Type 响应头提取字符集
  static String? extractCharsetFromContentType(String? contentType) {
    if (contentType == null || contentType.isEmpty) return null;
    return _headerCharsetReg.firstMatch(contentType)?.group(1)?.trim();
  }

  /// 从原始字节前 2KB 探测 HTML `<meta charset>` 声明
  static String? sniffHtmlMetaCharset(List<int> bytes) {
    if (bytes.isEmpty) return null;
    final sampleLen = bytes.length < 2048 ? bytes.length : 2048;
    final headAscii = latin1.decode(bytes.sublist(0, sampleLen), allowInvalid: true);
    return _metaCharsetReg.firstMatch(headAscii)?.group(1)?.trim();
  }

  /// 智能解码响应字节流并返回解码结果与命中字符集名
  static ({String text, String charset}) decodeWithInfo(
    List<int> bytes, {
    String? explicitCharset,
    String? contentType,
  }) {
    if (bytes.isEmpty) return (text: '', charset: 'utf-8');

    // 1. 显式 URL 字符集或 HTTP 响应头字符集命中 GBK 家族
    final headerCharset = extractCharsetFromContentType(contentType);
    if (isGbkFamily(explicitCharset) || isGbkFamily(headerCharset)) {
      return (text: _decodeGbkSafe(bytes), charset: 'gbk');
    }

    // 2. HTML <meta charset="gbk/gb2312"> 嗅探
    final metaCharset = sniffHtmlMetaCharset(bytes);
    if (isGbkFamily(metaCharset)) {
      return (text: _decodeGbkSafe(bytes), charset: 'gbk');
    }

    // 3. 严格 UTF-8 解码（合法 UTF-8 直接返回）
    try {
      final strictUtf8 = utf8.decode(bytes);
      return (text: strictUtf8, charset: 'utf-8');
    } on FormatException {
      // 4. 非法 UTF-8 自动尝试 GBK 解码
      final gbkText = _decodeGbkSafe(bytes);
      if (gbkText.isNotEmpty) {
        return (text: gbkText, charset: 'gbk-auto');
      }
    }

    // 5. 终极宽松 UTF-8 兜底
    return (
      text: const Utf8Decoder(allowMalformed: true).convert(bytes),
      charset: 'utf-8-malformed',
    );
  }

  static String decodeBytes(
    List<int> bytes, {
    String? explicitCharset,
    String? contentType,
  }) =>
      decodeWithInfo(
        bytes,
        explicitCharset: explicitCharset,
        contentType: contentType,
      ).text;

  static String _decodeGbkSafe(List<int> bytes) {
    try {
      return gbk.decode(bytes);
    } catch (_) {
      return const Utf8Decoder(allowMalformed: true).convert(bytes);
    }
  }
}
