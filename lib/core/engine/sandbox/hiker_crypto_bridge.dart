import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto;
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:pointycastle/export.dart' as pc;

/// 海阔视界跨平台加密解密原生桥接中枢 (HikerCryptoBridge)
///
/// 封装 MD5、SHA1/256、Base64、AES(ECB/PKCS7)、RSA 原生算法与 QuickJS 运行时通道。
class HikerCryptoBridge {
  /// MD5 哈希计算 (Hex 字符串)
  static String md5Hex(String input) {
    return crypto.md5.convert(utf8.encode(input)).toString();
  }

  /// SHA1 哈希计算 (Hex 字符串)
  static String sha1Hex(String input) {
    return crypto.sha1.convert(utf8.encode(input)).toString();
  }

  /// SHA256 哈希计算 (Hex 字符串)
  static String sha256Hex(String input) {
    return crypto.sha256.convert(utf8.encode(input)).toString();
  }

  /// 对齐海阔 Base64 编码
  static String base64Encode(String input) {
    return base64.encode(utf8.encode(input));
  }

  /// 对齐海阔 Base64 解码 (容错异常字符)
  static String base64Decode(String input) {
    try {
      final clean = input.replaceAll(RegExp(r'\s+'), '');
      return utf8.decode(base64.decode(clean), allowMalformed: true);
    } catch (_) {
      return '';
    }
  }

  /// 补齐 AES 32位密钥 (对齐海阔 Android 原生 JSEngine.java)
  static Uint8List? padHikerAesKey(String key) {
    final src = utf8.encode(key);
    if (src.length > 32) return null;
    final target = Uint8List(32)..fillRange(0, 32, 0x30); // 字符 '0'
    target.setRange(0, src.length, src);
    return target;
  }

  /// AES ECB/PKCS7 加密为 Base64
  static String hikerAesEncode(String key, String value) {
    try {
      final padded = padHikerAesKey(key);
      if (padded == null) return '';
      final encrypter = enc.Encrypter(
        enc.AES(enc.Key(padded), mode: enc.AESMode.ecb, padding: 'PKCS7'),
      );
      return encrypter.encrypt(value).base64;
    } catch (_) {
      return '';
    }
  }

  /// AES ECB/PKCS7 解密
  static String hikerAesDecode(String key, String value) {
    try {
      final padded = padHikerAesKey(key);
      if (padded == null) return '';
      final encrypter = enc.Encrypter(
        enc.AES(enc.Key(padded), mode: enc.AESMode.ecb, padding: 'PKCS7'),
      );
      return encrypter.decrypt64(value);
    } catch (_) {
      return '';
    }
  }

  /// 格式化 RSA PEM 密钥文本
  static String formatRsaPemKey(String rawKey, {bool isPrivate = false}) {
    final cleaned = rawKey.replaceAll(RegExp(r'\s+'), '');
    final type = isPrivate ? 'PRIVATE KEY' : 'PUBLIC KEY';
    final lines = RegExp(r'.{1,64}').allMatches(cleaned).map((m) => m.group(0)!).join('\n');
    return '-----BEGIN $type-----\n$lines\n-----END $type-----';
  }

  /// RSA 公钥加密 (分段 PKCS1)
  static String hikerRsaEncrypt(String data, String key, {Map<String, dynamic>? options}) {
    if (data.isEmpty || key.isEmpty) return '';
    try {
      final parser = enc.RSAKeyParser();
      final pem = formatRsaPemKey(key, isPrivate: false);
      final publicKey = parser.parse(pem) as pc.RSAPublicKey;
      final encrypter = enc.Encrypter(enc.RSA(publicKey: publicKey, encoding: enc.RSAEncoding.PKCS1));

      final bytes = utf8.encode(data);
      final modulusBytes = (publicKey.modulus!.bitLength + 7) ~/ 8;
      final maxBlock = (modulusBytes > 11) ? (modulusBytes - 11) : 117;

      final out = BytesBuilder(copy: false);
      for (int offset = 0; offset < bytes.length; offset += maxBlock) {
        final end = (offset + maxBlock < bytes.length) ? (offset + maxBlock) : bytes.length;
        final chunk = Uint8List.sublistView(Uint8List.fromList(bytes), offset, end);
        final encrypted = encrypter.encryptBytes(chunk);
        out.add(encrypted.bytes);
      }
      return base64.encode(out.takeBytes());
    } catch (e) {
      debugPrint('[HikerCryptoBridge] rsaEncrypt error: $e');
      return '';
    }
  }

  /// RSA 私钥解密 (分段 PKCS1)
  static String hikerRsaDecrypt(String data, String key, {Map<String, dynamic>? options}) {
    if (data.isEmpty || key.isEmpty) return '';
    try {
      final parser = enc.RSAKeyParser();
      final pem = formatRsaPemKey(key, isPrivate: true);
      final privateKey = parser.parse(pem) as pc.RSAPrivateKey;
      final encrypter = enc.Encrypter(enc.RSA(privateKey: privateKey, encoding: enc.RSAEncoding.PKCS1));

      final cipherBytes = base64.decode(data);
      final modulusBytes = (privateKey.modulus!.bitLength + 7) ~/ 8;
      final maxBlock = modulusBytes > 0 ? modulusBytes : 128;

      final out = BytesBuilder(copy: false);
      for (int offset = 0; offset < cipherBytes.length; offset += maxBlock) {
        final end = (offset + maxBlock < cipherBytes.length) ? (offset + maxBlock) : cipherBytes.length;
        final chunk = Uint8List.sublistView(cipherBytes, offset, end);
        final decrypted = encrypter.decryptBytes(enc.Encrypted(chunk));
        out.add(decrypted);
      }
      return utf8.decode(out.takeBytes(), allowMalformed: true);
    } catch (e) {
      debugPrint('[HikerCryptoBridge] rsaDecrypt error: $e');
      return '';
    }
  }

  /// 注册原生加密通道到 QuickJS 运行时
  static void registerChannels(JavascriptRuntime jsRuntime) {
    jsRuntime.onMessage('__native_md5', (dynamic args) {
      return md5Hex(args?.toString() ?? '');
    });

    jsRuntime.onMessage('__native_sha1', (dynamic args) {
      return sha1Hex(args?.toString() ?? '');
    });

    jsRuntime.onMessage('__native_sha256', (dynamic args) {
      return sha256Hex(args?.toString() ?? '');
    });

    jsRuntime.onMessage('__native_base64Encode', (dynamic args) {
      return base64Encode(args?.toString() ?? '');
    });

    jsRuntime.onMessage('__native_base64Decode', (dynamic args) {
      return base64Decode(args?.toString() ?? '');
    });

    jsRuntime.onMessage('__native_aesEncode', (dynamic args) {
      final map = _safeMap(args);
      if (map == null) return '';
      return hikerAesEncode(
        map['key']?.toString() ?? '',
        map['value']?.toString() ?? '',
      );
    });

    jsRuntime.onMessage('__native_aesDecode', (dynamic args) {
      final map = _safeMap(args);
      if (map == null) return '';
      return hikerAesDecode(
        map['key']?.toString() ?? '',
        map['value']?.toString() ?? '',
      );
    });

    jsRuntime.onMessage('__native_rsaEncrypt', (dynamic args) {
      final map = _safeMap(args);
      if (map == null) return '';
      return hikerRsaEncrypt(
        map['data']?.toString() ?? '',
        map['key']?.toString() ?? '',
        options: map['options'] is Map ? Map<String, dynamic>.from(map['options']) : null,
      );
    });

    jsRuntime.onMessage('__native_rsaDecrypt', (dynamic args) {
      final map = _safeMap(args);
      if (map == null) return '';
      return hikerRsaDecrypt(
        map['data']?.toString() ?? '',
        map['key']?.toString() ?? '',
        options: map['options'] is Map ? Map<String, dynamic>.from(map['options']) : null,
      );
    });
  }

  /// 生成 JavaScript 层的加密解密垫片代码
  static String getJsCryptoShim() {
    return r'''
      var global = (typeof globalThis !== 'undefined') ? globalThis : (typeof global !== 'undefined' ? global : this);
      var window = (typeof window !== 'undefined') ? window : global;
      var $ = (global && global.$) ? global.$ : {};

      global.md5 = global.md5 || function(val) {
        try {
          if (typeof CryptoJS !== 'undefined' && CryptoJS.MD5) {
            return CryptoJS.MD5(String(val != null ? val : '')).toString();
          }
        } catch (_) {}
        return String(sendMessage('__native_md5', String(val != null ? val : '')) || '');
      };

      global.sha1 = global.sha1 || function(val) {
        try {
          if (typeof CryptoJS !== 'undefined' && CryptoJS.SHA1) {
            return CryptoJS.SHA1(String(val != null ? val : '')).toString();
          }
        } catch (_) {}
        return String(sendMessage('__native_sha1', String(val != null ? val : '')) || '');
      };

      global.sha256 = global.sha256 || function(val) {
        try {
          if (typeof CryptoJS !== 'undefined' && CryptoJS.SHA256) {
            return CryptoJS.SHA256(String(val != null ? val : '')).toString();
          }
        } catch (_) {}
        return String(sendMessage('__native_sha256', String(val != null ? val : '')) || '');
      };

      global.base64Encode = global.base64Encode || function(val) {
        return String(sendMessage('__native_base64Encode', String(val != null ? val : '')) || '');
      };

      global.base64Decode = global.base64Decode || function(val) {
        return String(sendMessage('__native_base64Decode', String(val != null ? val : '')) || '');
      };

      global.aesEncode = global.aesEncode || function(key, value) {
        return String(sendMessage('__native_aesEncode', JSON.stringify({ key: String(key || ''), value: String(value ?? '') })) || '');
      };

      global.aesDecode = global.aesDecode || function(key, value) {
        return String(sendMessage('__native_aesDecode', JSON.stringify({ key: String(key || ''), value: String(value ?? '') })) || '');
      };

      global.rsaEncrypt = global.rsaEncrypt || function(data, key, options) {
        return String(sendMessage('__native_rsaEncrypt', JSON.stringify({ data: String(data ?? ''), key: String(key ?? ''), options: options })) || '');
      };

      global.rsaDecrypt = global.rsaDecrypt || function(data, key, options) {
        return String(sendMessage('__native_rsaDecrypt', JSON.stringify({ data: String(data ?? ''), key: String(key ?? ''), options: options })) || '');
      };

      window.md5 = global.md5;
      window.sha1 = global.sha1;
      window.sha256 = global.sha256;
      window.base64Encode = global.base64Encode;
      window.base64Decode = global.base64Decode;
      window.aesEncode = global.aesEncode;
      window.aesDecode = global.aesDecode;
      window.rsaEncrypt = global.rsaEncrypt;
      window.rsaDecrypt = global.rsaDecrypt;

      $.md5 = global.md5;
      $.sha1 = global.sha1;
      $.sha256 = global.sha256;
      $.base64Encode = global.base64Encode;
      $.base64Decode = global.base64Decode;
      $.aesEncode = global.aesEncode;
      $.aesDecode = global.aesDecode;
      $.rsaEncrypt = global.rsaEncrypt;
      $.rsaDecrypt = global.rsaDecrypt;
    ''';
  }

  static Map<String, dynamic>? _safeMap(dynamic v) {
    if (v is Map) return Map<String, dynamic>.from(v);
    if (v is String && v.isNotEmpty) {
      try {
        final d = jsonDecode(v);
        if (d is Map) return Map<String, dynamic>.from(d);
      } catch (_) {}
    }
    return null;
  }
}
