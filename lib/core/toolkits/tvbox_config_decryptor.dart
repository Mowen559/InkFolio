import 'dart:convert';
import 'dart:typed_data';
import 'package:encrypt/encrypt.dart' as enc;

/// TVBox 加密订阅与隐写配置解包器（支持明文/注释JSON、`**Base64`、图片尾隐写与 `$#key#$` AES-128-CBC 协议）
class TvBoxConfigDecryptor {
  TvBoxConfigDecryptor._();

  /// 从原始字符串或二进制字节尝试解包为 JSON 文本；若不属于受支持格式则原样返回裁剪文本
  static String decryptToJsonText(String rawText, {List<int>? rawBytes}) {
    if (rawBytes != null && rawBytes.isNotEmpty) {
      final fromBytes = _tryExtractStarBase64FromBytes(rawBytes);
      if (fromBytes != null) return fromBytes;
    }

    final trimmed = rawText.replaceFirst('\uFEFF', '').trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) return trimmed;

    final starIdx = trimmed.lastIndexOf('**');
    if (starIdx != -1) {
      final decoded = _tryDecodeBase64Json(trimmed.substring(starIdx + 2));
      if (decoded != null) return decoded;
    }

    final compact = trimmed.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    if (compact.startsWith('2423') && compact.contains('2324')) {
      final aesPlain = _tryDecryptTvBoxHexAes(compact);
      if (aesPlain != null) return aesPlain;
    }

    final directB64 = _tryDecodeBase64Json(trimmed);
    if (directB64 != null) return directB64;

    return trimmed;
  }

  static String? _tryExtractStarBase64FromBytes(List<int> bytes) {
    // 反向寻找 `**` (0x2A, 0x2A)，避免图片二进制前置字节破坏 UTF-8 解码
    var markerIdx = -1;
    for (var i = bytes.length - 2; i >= 0; i--) {
      if (bytes[i] == 0x2A && bytes[i + 1] == 0x2A) {
        markerIdx = i;
        break;
      }
    }
    if (markerIdx == -1) return null;
    final tail = String.fromCharCodes(bytes.sublist(markerIdx + 2));
    return _tryDecodeBase64Json(tail);
  }

  static String? _tryDecodeBase64Json(String candidate) {
    final clean = candidate.replaceAll(RegExp(r'\s+'), '').replaceAll('-', '+').replaceAll('_', '/');
    if (clean.length < 8) return null;
    final padded = clean.padRight((clean.length + 3) ~/ 4 * 4, '=');
    try {
      final raw = base64.decode(padded);
      final text = utf8.decode(raw, allowMalformed: true).replaceFirst('\uFEFF', '').trim();
      if (_looksLikeJsonOrCommented(text)) return text;
    } catch (_) {}
    return null;
  }

  static String? _tryDecryptTvBoxHexAes(String compactHex) {
    final sep = compactHex.indexOf('2324', 4);
    if (sep <= 4) return null;
    final keySeed = _hexToBytes(compactHex.substring(4, sep));
    if (keySeed == null || keySeed.isEmpty) return null;
    final key = enc.Key(_pad16AsciiZero(keySeed));
    final rest = compactHex.substring(sep + 4);
    if (rest.length < 32 || rest.length.isOdd) return null;

    final attempts = <({List<int>? cipher, List<int>? iv})>[
      if (rest.length > 26)
        (
          cipher: _hexToBytes(rest.substring(0, rest.length - 26)),
          iv: _pad16AsciiZero(_hexToBytes(rest.substring(rest.length - 26)) ?? const []),
        ),
      if (rest.length > 32)
        (
          cipher: _hexToBytes(rest.substring(0, rest.length - 32)),
          iv: _hexToBytes(rest.substring(rest.length - 32)),
        ),
      (cipher: _hexToBytes(rest), iv: _pad16AsciiZero(keySeed)),
    ];

    for (final a in attempts) {
      if (a.cipher == null || a.cipher!.isEmpty || a.iv == null || a.iv!.length != 16) continue;
      if (a.cipher!.length % 16 != 0) continue;
      try {
        final decrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
        final decryptedBytes = decrypter.decryptBytes(
          enc.Encrypted(Uint8List.fromList(a.cipher!)),
          iv: enc.IV(Uint8List.fromList(a.iv!)),
        );
        final text = utf8.decode(decryptedBytes, allowMalformed: true).replaceFirst('\uFEFF', '').trim();
        if (_looksLikeJsonOrCommented(text)) return text;
      } catch (_) {}
    }
    return null;
  }

  static bool _looksLikeJsonOrCommented(String text) {
    final t = text.trimLeft();
    return t.startsWith('{') || t.startsWith('[') || t.startsWith('//') || t.startsWith('/*');
  }

  static Uint8List _pad16AsciiZero(List<int> src) {
    final out = Uint8List(16);
    for (var i = 0; i < 16; i++) {
      out[i] = i < src.length ? src[i] : 0x30;
    }
    return out;
  }

  static Uint8List? _hexToBytes(String hex) {
    if (hex.isEmpty || hex.length.isOdd) return null;
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < hex.length; i += 2) {
      final b = int.tryParse(hex.substring(i, i + 2), radix: 16);
      if (b == null) return null;
      out[i ~/ 2] = b;
    }
    return out;
  }
}
