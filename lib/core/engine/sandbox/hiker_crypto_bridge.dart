import 'dart:convert';
import 'dart:math';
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

  static Uint8List _bigIntTo32Bytes(BigInt number) {
    var hex = number.toRadixString(16);
    if (hex.length % 2 != 0) hex = '0' + hex;
    final bytes = Uint8List(32);
    final src = List<int>.generate(
      hex.length ~/ 2,
      (i) => int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16),
    );
    if (src.length > 32) {
      bytes.setRange(0, 32, src.sublist(src.length - 32));
    } else {
      bytes.setRange(32 - src.length, 32, src);
    }
    return bytes;
  }

  static Uint8List _hexToUint8List(String hex) {
    final clean = hex.replaceAll(RegExp(r'\s+'), '');
    final len = clean.length ~/ 2;
    final bytes = Uint8List(len);
    for (int i = 0; i < len; i++) {
      bytes[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return bytes;
  }

  /// ECDH secp256r1 密钥对生成 (返回未压缩 65 字节公钥与私钥 Hex)
  static Map<String, dynamic> ecdhGenerateKeyPair() {
    final domain = pc.ECDomainParameters('secp256r1');
    final secureRandom = pc.FortunaRandom()
      ..seed(
        pc.KeyParameter(
          Uint8List.fromList(List.generate(32, (i) => Random.secure().nextInt(256))),
        ),
      );
    final keyParams = pc.ECKeyGeneratorParameters(domain);
    final keyGen = pc.ECKeyGenerator()
      ..init(pc.ParametersWithRandom(keyParams, secureRandom));
    final pair = keyGen.generateKeyPair();
    final pub = pair.publicKey as pc.ECPublicKey;
    final priv = pair.privateKey as pc.ECPrivateKey;

    final q = pub.Q!;
    final xBytes = _bigIntTo32Bytes(q.x!.toBigInteger()!);
    final yBytes = _bigIntTo32Bytes(q.y!.toBigInteger()!);

    final uncompressed = Uint8List(65);
    uncompressed[0] = 0x04;
    uncompressed.setRange(1, 33, xBytes);
    uncompressed.setRange(33, 65, yBytes);

    return {
      'privateKeyHex': priv.d!.toRadixString(16).padLeft(64, '0'),
      'publicKeyB64': base64.encode(uncompressed),
      'xBytes': List<int>.from(xBytes),
      'yBytes': List<int>.from(yBytes),
    };
  }

  /// ECDH 共享密钥计算 (返回 32 字节共享密钥 Hex 与字节数组)
  static Map<String, dynamic> ecdhComputeSecret(String privHex, String serverPubB64) {
    final domain = pc.ECDomainParameters('secp256r1');
    final privBigInt = BigInt.parse(privHex, radix: 16);
    final privKey = pc.ECPrivateKey(privBigInt, domain);

    final serverBytes = base64.decode(serverPubB64.replaceAll(RegExp(r'\s+'), ''));
    if (serverBytes.length < 65) {
      throw ArgumentError('Invalid server public key length: ${serverBytes.length}');
    }

    final xHex = serverBytes.sublist(1, 33).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final yHex = serverBytes.sublist(33, 65).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final pubX = BigInt.parse(xHex, radix: 16);
    final pubY = BigInt.parse(yHex, radix: 16);
    final serverPoint = domain.curve.createPoint(pubX, pubY);
    final serverPubKey = pc.ECPublicKey(serverPoint, domain);

    final agreement = pc.ECDHBasicAgreement()..init(privKey);
    final secretBigInt = agreement.calculateAgreement(serverPubKey);
    final secretBytes = _bigIntTo32Bytes(secretBigInt);
    return {
      'secretHex': secretBytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      'secretBytes': List<int>.from(secretBytes),
    };
  }

  /// AES-GCM 加密
  static List<int> aesGcmEncrypt({
    required Uint8List key,
    required Uint8List iv,
    required Uint8List plaintext,
    Uint8List? aad,
  }) {
    final cipher = pc.GCMBlockCipher(pc.AESEngine());
    final params = pc.AEADParameters(pc.KeyParameter(key), 128, iv, aad ?? Uint8List(0));
    cipher.init(true, params);
    final ciphertextWithTag = cipher.process(plaintext);
    return List<int>.from(ciphertextWithTag);
  }

  /// AES-GCM 解密
  static List<int> aesGcmDecrypt({
    required Uint8List key,
    required Uint8List iv,
    required Uint8List ciphertextWithTag,
    Uint8List? aad,
  }) {
    final cipher = pc.GCMBlockCipher(pc.AESEngine());
    final params = pc.AEADParameters(pc.KeyParameter(key), 128, iv, aad ?? Uint8List(0));
    cipher.init(false, params);
    final plain = cipher.process(ciphertextWithTag);
    return List<int>.from(plain);
  }

  /// ChaCha20-Poly1305 加密
  static List<int> chacha20Poly1305Encrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List plaintext,
    Uint8List? aad,
  }) {
    if (key.length != 32) {
      final padded = Uint8List(32);
      if (key.length > 32) {
        padded.setRange(0, 32, key.sublist(0, 32));
      } else {
        padded.setRange(0, key.length, key);
      }
      key = padded;
    }
    if (nonce.length != 12) {
      final padded = Uint8List(12);
      if (nonce.length > 12) {
        padded.setRange(0, 12, nonce.sublist(0, 12));
      } else {
        padded.setRange(0, nonce.length, nonce);
      }
      nonce = padded;
    }
    final encipher = pc.ChaCha20Poly1305(pc.ChaCha7539Engine(), pc.Poly1305());
    final params = pc.AEADParameters(pc.KeyParameter(key), 128, nonce, aad ?? Uint8List(0));
    encipher.init(true, params);
    final out = Uint8List(plaintext.length + 16);
    final len = encipher.processBytes(plaintext, 0, plaintext.length, out, 0);
    encipher.doFinal(out, len);
    return List<int>.from(out);
  }

  /// ChaCha20-Poly1305 解密
  static List<int> chacha20Poly1305Decrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List ciphertextWithTag,
    Uint8List? aad,
  }) {
    if (key.length != 32) {
      final padded = Uint8List(32);
      if (key.length > 32) {
        padded.setRange(0, 32, key.sublist(0, 32));
      } else {
        padded.setRange(0, key.length, key);
      }
      key = padded;
    }
    if (nonce.length != 12) {
      final padded = Uint8List(12);
      if (nonce.length > 12) {
        padded.setRange(0, 12, nonce.sublist(0, 12));
      } else {
        padded.setRange(0, nonce.length, nonce);
      }
      nonce = padded;
    }
    final decipher = pc.ChaCha20Poly1305(pc.ChaCha7539Engine(), pc.Poly1305());
    final params = pc.AEADParameters(pc.KeyParameter(key), 128, nonce, aad ?? Uint8List(0));
    decipher.init(false, params);
    final outLen = ciphertextWithTag.length > 16 ? ciphertextWithTag.length - 16 : 0;
    final decrypted = Uint8List(outLen);
    final dLen = decipher.processBytes(ciphertextWithTag, 0, ciphertextWithTag.length, decrypted, 0);
    decipher.doFinal(decrypted, dLen);
    return List<int>.from(decrypted);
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

    jsRuntime.onMessage('__native_ecdh_generateKeyPair', (dynamic args) {
      try {
        return jsonEncode(ecdhGenerateKeyPair());
      } catch (e) {
        debugPrint('[HikerCryptoBridge] ecdhGenerateKeyPair err: $e');
        return '{}';
      }
    });

    jsRuntime.onMessage('__native_ecdh_computeSecret', (dynamic args) {
      try {
        final map = _safeMap(args);
        if (map == null) return '{}';
        final privHex = map['privateKeyHex']?.toString() ?? '';
        final serverPubB64 = map['serverPubB64']?.toString() ?? '';
        return jsonEncode(ecdhComputeSecret(privHex, serverPubB64));
      } catch (e) {
        debugPrint('[HikerCryptoBridge] ecdhComputeSecret err: $e');
        return '{}';
      }
    });

    jsRuntime.onMessage('__native_aes_gcm_encrypt', (dynamic args) {
      try {
        final map = _safeMap(args);
        if (map == null) return '[]';
        final keyHex = map['keyHex']?.toString() ?? '';
        final ivHex = map['ivHex']?.toString() ?? '';
        final ptB64 = (map['dataB64'] ?? map['ptB64'])?.toString() ?? '';
        final aadHex = map['aadHex']?.toString();

        final keyBytes = _hexToUint8List(keyHex);
        final ivBytes = _hexToUint8List(ivHex);
        final ptBytes = Uint8List.fromList(base64.decode(ptB64));
        final aadBytes = aadHex != null && aadHex.isNotEmpty ? _hexToUint8List(aadHex) : null;
        final ct = aesGcmEncrypt(
          key: keyBytes,
          iv: ivBytes,
          plaintext: ptBytes,
          aad: aadBytes,
        );
        return jsonEncode(ct);
      } catch (e) {
        debugPrint('[HikerCryptoBridge] aesGcmEncrypt err: $e');
        return '[]';
      }
    });

    jsRuntime.onMessage('__native_aes_gcm_decrypt', (dynamic args) {
      try {
        final map = _safeMap(args);
        if (map == null) return '[]';
        final keyHex = map['keyHex']?.toString() ?? '';
        final ivHex = map['ivHex']?.toString() ?? '';
        final ctB64 = (map['dataB64'] ?? map['ctB64'])?.toString() ?? '';
        final aadHex = map['aadHex']?.toString();

        final keyBytes = _hexToUint8List(keyHex);
        final ivBytes = _hexToUint8List(ivHex);
        final ctBytes = Uint8List.fromList(base64.decode(ctB64));
        final aadBytes = aadHex != null && aadHex.isNotEmpty ? _hexToUint8List(aadHex) : null;
        final plain = aesGcmDecrypt(
          key: keyBytes,
          iv: ivBytes,
          ciphertextWithTag: ctBytes,
          aad: aadBytes,
        );
        return jsonEncode(plain);
      } catch (e) {
        debugPrint('[HikerCryptoBridge] aesGcmDecrypt err: $e');
        return '[]';
      }
    });

    jsRuntime.onMessage('__native_chacha20_poly1305_encrypt', (dynamic args) {
      try {
        final map = _safeMap(args);
        if (map == null) return '[]';
        final keyHex = map['keyHex']?.toString() ?? '';
        final nonceHex = map['nonceHex']?.toString() ?? '';
        final ptB64 = (map['dataB64'] ?? map['ptB64'])?.toString() ?? '';
        final aadHex = map['aadHex']?.toString();

        final keyBytes = _hexToUint8List(keyHex);
        final nonceBytes = _hexToUint8List(nonceHex);
        final ptBytes = Uint8List.fromList(base64.decode(ptB64));
        final aadBytes = aadHex != null && aadHex.isNotEmpty ? _hexToUint8List(aadHex) : null;
        final ct = chacha20Poly1305Encrypt(
          key: keyBytes,
          nonce: nonceBytes,
          plaintext: ptBytes,
          aad: aadBytes,
        );
        return jsonEncode(ct);
      } catch (e) {
        debugPrint('[HikerCryptoBridge] chacha20Poly1305Encrypt err: $e');
        return '[]';
      }
    });

    jsRuntime.onMessage('__native_chacha20_poly1305_decrypt', (dynamic args) {
      try {
        final map = _safeMap(args);
        if (map == null) return '[]';
        final keyHex = map['keyHex']?.toString() ?? '';
        final nonceHex = map['nonceHex']?.toString() ?? '';
        final ctB64 = (map['dataB64'] ?? map['ctB64'])?.toString() ?? '';
        final aadHex = map['aadHex']?.toString();

        final keyBytes = _hexToUint8List(keyHex);
        final nonceBytes = _hexToUint8List(nonceHex);
        final ctBytes = Uint8List.fromList(base64.decode(ctB64));
        final aadBytes = aadHex != null && aadHex.isNotEmpty ? _hexToUint8List(aadHex) : null;
        final plain = chacha20Poly1305Decrypt(
          key: keyBytes,
          nonce: nonceBytes,
          ciphertextWithTag: ctBytes,
          aad: aadBytes,
        );
        return jsonEncode(plain);
      } catch (e) {
        debugPrint('[HikerCryptoBridge] chacha20Poly1305Decrypt err: $e');
        return '[]';
      }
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

      // ==========================================
      // Java & Android 密码学与反射底层垫片全生态增强
      // ==========================================
      if (!global.java) global.java = {};
      if (!global.java.lang) global.java.lang = {};
      if (!global.java.util) global.java.util = {};
      if (!global.java.security) global.java.security = {};
      if (!global.javax) global.javax = {};
      if (!global.javax.crypto) global.javax.crypto = {};
      if (!global.javax.crypto.spec) global.javax.crypto.spec = {};
      if (!global.Packages) global.Packages = {};

      // 1. Arraycopy & copyOfRange & Array.newInstance 增强
      global.java.lang.System = global.java.lang.System || {};
      global.java.lang.System.arraycopy = function(src, srcPos, dest, destPos, length) {
        if (!src || !dest) return;
        for (var i = 0; i < length; i++) {
          dest[destPos + i] = src[srcPos + i];
        }
      };

      global.java.util.Arrays = global.java.util.Arrays || {};
      global.java.util.Arrays.copyOfRange = function(arr, from, to) {
        if (!arr) return [];
        var len = to - from;
        var isTyped = (typeof Uint8Array !== 'undefined' && (arr instanceof Uint8Array || arr instanceof Int8Array));
        var out = isTyped ? new arr.constructor(len) : new Int8Array(len);
        for (var i = 0; i < len; i++) {
          var val = typeof arr.charCodeAt === 'function' ? arr.charCodeAt(from + i) : arr[from + i];
          out[i] = (val != null ? val : 0) & 0xff;
        }
        return out;
      };

      if (!global.java.lang.reflect) global.java.lang.reflect = {};
      global.java.lang.reflect.Array = global.java.lang.reflect.Array || {};
      global.java.lang.reflect.Array.newInstance = function(type, length) {
        return new Int8Array(length);
      };

      // 1.5 java.math.BigInteger 支持 (signum, byte[]) 构造与 Hex 输出
      if (!global.java.math) global.java.math = {};
      function MyBigInteger(arg1, arg2) {
        if (typeof arg2 !== 'undefined' && (Array.isArray(arg2) || arg2 instanceof Int8Array || arg2 instanceof Uint8Array)) {
          var hex = '';
          for (var i = 0; i < arg2.length; i++) {
            hex += ('0' + (arg2[i] & 0xff).toString(16)).slice(-2);
          }
          this._hex = hex || '0';
          this._sign = arg1 >= 0 ? 1 : -1;
        } else if (typeof arg1 === 'string') {
          if (typeof arg2 === 'number') {
            this._hex = parseInt(arg1, arg2).toString(16);
          } else {
            this._hex = arg1.replace(/^0x/i, '');
          }
          this._sign = 1;
        } else if (typeof arg1 === 'number') {
          this._hex = Math.abs(arg1).toString(16);
          this._sign = arg1 >= 0 ? 1 : -1;
        } else if (Array.isArray(arg1) || arg1 instanceof Int8Array || arg1 instanceof Uint8Array) {
          var hex = '';
          for (var i = 0; i < arg1.length; i++) {
            hex += ('0' + (arg1[i] & 0xff).toString(16)).slice(-2);
          }
          this._hex = hex || '0';
          this._sign = 1;
        } else {
          this._hex = '0';
          this._sign = 1;
        }
      }
      MyBigInteger.prototype.toString = function(radix) {
        if (!radix || radix === 16) return this._hex;
        try {
          if (typeof BigInt !== 'undefined') {
            var bi = BigInt('0x' + this._hex);
            return (this._sign < 0 ? '-' : '') + bi.toString(radix);
          }
        } catch (_) {}
        return this._hex;
      };
      MyBigInteger.prototype.toByteArray = function() {
        var hex = this._hex;
        if (hex.length % 2 !== 0) hex = '0' + hex;
        var out = new Int8Array(hex.length / 2);
        for (var i = 0; i < hex.length; i += 2) {
          var b = parseInt(hex.substr(i, 2), 16);
          out[i / 2] = b > 127 ? b - 256 : b;
        }
        return out;
      };
      global.java.math.BigInteger = MyBigInteger;
      global.BigInteger = MyBigInteger;

      // 2. 纯二进制字节流 Base64 编解码器 (杜绝 UTF-8 字符扩张与乱码)
      var _b64Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=';
      function _rawBytesToBase64(bytes) {
        if (!bytes) return '';
        var output = '';
        var i = 0;
        var len = bytes.length;
        while (i < len) {
          var b1 = bytes[i++] & 0xff;
          var b2 = i < len ? (bytes[i++] & 0xff) : NaN;
          var b3 = i < len ? (bytes[i++] & 0xff) : NaN;

          var enc1 = b1 >> 2;
          var enc2 = ((b1 & 3) << 4) | (isNaN(b2) ? 0 : (b2 >> 4));
          var enc3 = isNaN(b2) ? 64 : (((b2 & 15) << 2) | (isNaN(b3) ? 0 : (b3 >> 6)));
          var enc4 = isNaN(b3) ? 64 : (b3 & 63);

          output += _b64Alphabet.charAt(enc1) + _b64Alphabet.charAt(enc2) + _b64Alphabet.charAt(enc3) + _b64Alphabet.charAt(enc4);
        }
        return output;
      }

      function _base64ToRawBytes(str) {
        if (!str) return new Int8Array(0);
        var normalized = String(str).replace(/\s+/g, '').replace(/-/g, '+').replace(/_/g, '/');
        while (normalized.length % 4 !== 0) normalized += '=';
        var i = 0;
        var out = [];
        while (i < normalized.length) {
          var enc1 = _b64Alphabet.indexOf(normalized.charAt(i++));
          var enc2 = _b64Alphabet.indexOf(normalized.charAt(i++));
          var enc3 = _b64Alphabet.indexOf(normalized.charAt(i++));
          var enc4 = _b64Alphabet.indexOf(normalized.charAt(i++));
          if (enc1 < 0 || enc2 < 0) break;
          var b1 = (enc1 << 2) | (enc2 >> 4);
          var b2 = ((enc2 & 15) << 4) | (enc3 >> 2);
          var b3 = ((enc3 & 3) << 6) | enc4;
          out.push(b1 > 127 ? b1 - 256 : b1);
          if (enc3 >= 0 && enc3 !== 64) out.push(b2 > 127 ? b2 - 256 : b2);
          if (enc4 >= 0 && enc4 !== 64) out.push(b3 > 127 ? b3 - 256 : b3);
        }
        return new Int8Array(out);
      }

      global.java.util.Base64 = {
        getEncoder: function() {
          return {
            encodeToString: function(bytes) {
              return _rawBytesToBase64(bytes);
            }
          };
        },
        getDecoder: function() {
          return {
            decode: function(str) {
              return _base64ToRawBytes(str);
            }
          };
        }
      };

      // 3. java.security.SecureRandom
      function SecureRandom() {}
      SecureRandom.prototype.nextBytes = function(bytes) {
        if (!bytes) return;
        var len = bytes.length || 0;
        for (var i = 0; i < len; i++) {
          bytes[i] = Math.floor(Math.random() * 256) - 128;
        }
      };
      SecureRandom.getInstance = function() { return new SecureRandom(); };
      global.java.security.SecureRandom = SecureRandom;

      // 4. 内部辅助函数
      function _bytesToHex(bytes) {
        if (!bytes) return '';
        var s = '';
        for (var i = 0; i < bytes.length; i++) {
          s += ('0' + (bytes[i] & 0xff).toString(16)).slice(-2);
        }
        return s;
      }
      function _bytesToB64(bytes) {
        return _rawBytesToBase64(bytes);
      }

      // 5. ECDH (KeyPairGenerator, KeyAgreement, KeyFactory, ECPoint, ECPublicKeySpec)
      var realSpec = {
        ECGenParameterSpec: function(name) { this.name = name; },
        ECPoint: function(x, y) {
          this.x = x;
          this.y = y;
          this.getAffineX = function() { return this.x; };
          this.getAffineY = function() { return this.y; };
        },
        ECPublicKeySpec: function(point, params) { this.point = point; this.params = params; }
      };
      global.java.security.spec = realSpec;

      global.java.security.KeyPairGenerator = {
        getInstance: function(algo) {
          return {
            initialize: function(params) {},
            generateKeyPair: function() {
              var raw = sendMessage('__native_ecdh_generateKeyPair', '');
              var data = {};
              try { data = JSON.parse(raw); } catch (_) {}
              var xArr = new Int8Array(data.xBytes || []);
              var yArr = new Int8Array(data.yBytes || []);
              var privHex = data.privateKeyHex || '';
              return {
                getPublic: function() {
                  return {
                    getW: function() {
                      return {
                        getAffineX: function() { return { toByteArray: function() { return xArr; } }; },
                        getAffineY: function() { return { toByteArray: function() { return yArr; } }; }
                      };
                    }
                  };
                },
                getPrivate: function() {
                  return {
                    privateKeyHex: privHex,
                    getParams: function() { return {}; }
                  };
                }
              };
            }
          };
        }
      };

      global.java.security.KeyFactory = {
        getInstance: function(algo) {
          return {
            generatePublic: function(spec) {
              return { spec: spec };
            }
          };
        }
      };

      global.javax.crypto.KeyAgreement = {
        getInstance: function(algo) {
          var _priv = null;
          var _pub = null;
          return {
            init: function(priv) { _priv = priv; },
            doPhase: function(pub, lastPhase) { _pub = pub; },
            generateSecret: function() {
              var privHex = (_priv && _priv.privateKeyHex) ? _priv.privateKeyHex : '';
              var serverPubB64 = '';
              if (_pub && _pub.serverPubB64) {
                serverPubB64 = _pub.serverPubB64;
              } else if (_pub && _pub.spec && _pub.spec.point) {
                var pt = _pub.spec.point;
                var xObj = pt.x || (typeof pt.getAffineX === 'function' ? pt.getAffineX() : null);
                var yObj = pt.y || (typeof pt.getAffineY === 'function' ? pt.getAffineY() : null);
                var xHex = xObj ? (typeof xObj.toString === 'function' ? xObj.toString(16) : String(xObj)) : '';
                var yHex = yObj ? (typeof yObj.toString === 'function' ? yObj.toString(16) : String(yObj)) : '';
                if (xHex.length % 2 !== 0) xHex = '0' + xHex;
                if (yHex.length % 2 !== 0) yHex = '0' + yHex;
                while (xHex.length < 64) xHex = '0' + xHex;
                while (yHex.length < 64) yHex = '0' + yHex;
                if (xHex.length > 64) xHex = xHex.slice(-64);
                if (yHex.length > 64) yHex = yHex.slice(-64);
                var ptBytes = new Uint8Array(65);
                ptBytes[0] = 4;
                for (var i = 0; i < 32; i++) {
                  ptBytes[1 + i] = parseInt(xHex.substr(i * 2, 2), 16);
                  ptBytes[33 + i] = parseInt(yHex.substr(i * 2, 2), 16);
                }
                serverPubB64 = _rawBytesToBase64(ptBytes);
              }
              var payload = JSON.stringify({ privateKeyHex: privHex, serverPubB64: serverPubB64 });
              var raw = sendMessage('__native_ecdh_computeSecret', payload);
              var res = {};
              try { res = JSON.parse(raw); } catch (_) {}
              return new Int8Array(res.secretBytes || []);
            }
          };
        }
      };

      // 6. MessageDigest (SHA-256 返回 byte[] / Int8Array)
      global.java.security.MessageDigest = {
        getInstance: function(algo) {
          var _buf = [];
          return {
            update: function(data) {
              if (!data) return;
              for (var i = 0; i < data.length; i++) _buf.push(data[i] & 0xff);
            },
            digest: function(input) {
              var data = input || _buf;
              _buf = [];
              var hexIn = _bytesToHex(data);
              if (typeof CryptoJS !== 'undefined' && CryptoJS.SHA256) {
                var words = CryptoJS.enc.Hex.parse(hexIn);
                var hashHex = CryptoJS.SHA256(words).toString(CryptoJS.enc.Hex);
                var out = new Int8Array(hashHex.length / 2);
                for (var i = 0; i < hashHex.length; i += 2) {
                  var b = parseInt(hashHex.substr(i, 2), 16);
                  out[i / 2] = b > 127 ? b - 256 : b;
                }
                return out;
              }
              return new Int8Array(32);
            }
          };
        }
      };

      // 7. Mac (HmacSHA256 返回 byte[] / Int8Array)
      global.javax.crypto.Mac = {
        getInstance: function(algo) {
          var _keyBytes = null;
          return {
            init: function(keySpec) {
              _keyBytes = (keySpec && keySpec.getEncoded) ? keySpec.getEncoded() : (keySpec ? (keySpec.key || keySpec) : null);
            },
            doFinal: function(dataBytes) {
              var keyHex = _bytesToHex(_keyBytes);
              var dataHex = _bytesToHex(dataBytes);
              if (typeof CryptoJS !== 'undefined' && CryptoJS.HmacSHA256) {
                var keyWords = CryptoJS.enc.Hex.parse(keyHex);
                var dataWords = CryptoJS.enc.Hex.parse(dataHex);
                var hmacHex = CryptoJS.HmacSHA256(dataWords, keyWords).toString(CryptoJS.enc.Hex);
                var out = new Int8Array(hmacHex.length / 2);
                for (var i = 0; i < hmacHex.length; i += 2) {
                  var b = parseInt(hmacHex.substr(i, 2), 16);
                  out[i / 2] = b > 127 ? b - 256 : b;
                }
                return out;
              }
              return new Int8Array(32);
            }
          };
        }
      };

      // 7. SecretKeySpec & IvParameterSpec & GCMParameterSpec 兼容
      var realCryptoSpec = {
        SecretKeySpec: function(key, algo) {
          this.key = key;
          this.algo = algo;
          this.getEncoded = function() { return this.key; };
        },
        IvParameterSpec: function(iv) {
          this.iv = iv;
          this.getIV = function() { return this.iv; };
        },
        GCMParameterSpec: function(tLen, iv) {
          this.tLen = tLen;
          this.iv = iv;
          this.getIV = function() { return this.iv; };
          this.getTLen = function() { return this.tLen; };
        }
      };
      global.javax.crypto.spec = realCryptoSpec;

      // 8. Cipher (AES/GCM/NoPadding, ChaCha20-Poly1305)
      var _origCipher = global.javax.crypto.Cipher;
      global.javax.crypto.Cipher = {
        DECRYPT_MODE: 2,
        ENCRYPT_MODE: 1,
        getInstance: function(algo, provider) {
          var normAlgo = String(algo || '').toUpperCase();
          if (normAlgo.indexOf('GCM') !== -1) {
            var _gMode = 2, _gKey = null, _gIv = null, _gAad = null;
            return {
              init: function(mode, keySpec, paramSpec) {
                _gMode = (typeof mode === 'number') ? mode : 2;
                _gKey = (keySpec && keySpec.getEncoded) ? keySpec.getEncoded() : (keySpec ? (keySpec.key || keySpec) : null);
                _gIv = (paramSpec && paramSpec.getIV) ? paramSpec.getIV() : (paramSpec ? (paramSpec.iv || paramSpec) : null);
              },
              updateAAD: function(aad) { _gAad = aad; },
              doFinal: function(data) {
                var isEncrypt = (_gMode === 1);
                var payload = JSON.stringify({
                  keyHex: _bytesToHex(_gKey),
                  ivHex: _bytesToHex(_gIv),
                  dataB64: _bytesToB64(data),
                  aadHex: _bytesToHex(_gAad)
                });
                var channel = isEncrypt ? '__native_aes_gcm_encrypt' : '__native_aes_gcm_decrypt';
                var raw = sendMessage(channel, payload);
                var arr = [];
                try { arr = JSON.parse(raw); } catch (_) {}
                return (typeof Buffer !== 'undefined') ? Buffer.from(arr) : ((typeof Uint8Array !== 'undefined') ? new Uint8Array(arr) : arr);
              }
            };
          }
          if (normAlgo.indexOf('CHACHA20') !== -1) {
            var _cMode = 2, _cKey = null, _cNonce = null, _cAad = null;
            return {
              init: function(mode, keySpec, paramSpec) {
                _cMode = (typeof mode === 'number') ? mode : 2;
                _cKey = (keySpec && keySpec.getEncoded) ? keySpec.getEncoded() : (keySpec ? (keySpec.key || keySpec) : null);
                _cNonce = (paramSpec && paramSpec.getIV) ? paramSpec.getIV() : (paramSpec ? (paramSpec.iv || paramSpec) : null);
              },
              updateAAD: function(aad) { _cAad = aad; },
              doFinal: function(data) {
                var isEncrypt = (_cMode === 1);
                var payload = JSON.stringify({
                  keyHex: _bytesToHex(_cKey),
                  nonceHex: _bytesToHex(_cNonce),
                  dataB64: _bytesToB64(data),
                  aadHex: _bytesToHex(_cAad)
                });
                var channel = isEncrypt ? '__native_chacha20_poly1305_encrypt' : '__native_chacha20_poly1305_decrypt';
                var raw = sendMessage(channel, payload);
                var arr = [];
                try { arr = JSON.parse(raw); } catch (_) {}
                return (typeof Buffer !== 'undefined') ? Buffer.from(arr) : ((typeof Uint8Array !== 'undefined') ? new Uint8Array(arr) : arr);
              }
            };
          }
          if (_origCipher && typeof _origCipher.getInstance === 'function') {
            return _origCipher.getInstance(algo, provider);
          }
          return { init: function() {}, doFinal: function() { return (typeof Uint8Array !== 'undefined') ? new Uint8Array(0) : []; } };
        }
      };

      // 9. BouncyCastle ChaCha20Poly1305 垫片
      if (!global.Packages.org) global.Packages.org = {};
      if (!global.Packages.org.bouncycastle) global.Packages.org.bouncycastle = {};
      if (!global.Packages.org.bouncycastle.jce) global.Packages.org.bouncycastle.jce = {};
      if (!global.Packages.org.bouncycastle.jce.provider) global.Packages.org.bouncycastle.jce.provider = {};
      global.Packages.org.bouncycastle.jce.provider.BouncyCastleProvider = function() {};

      if (!global.Packages.org.bouncycastle.crypto) global.Packages.org.bouncycastle.crypto = {};
      if (!global.Packages.org.bouncycastle.crypto.modes) global.Packages.org.bouncycastle.crypto.modes = {};
      if (!global.Packages.org.bouncycastle.crypto.params) global.Packages.org.bouncycastle.crypto.params = {};
      global.Packages.org.bouncycastle.crypto.params.KeyParameter = function(key) { this.key = key; };
      global.Packages.org.bouncycastle.crypto.params.AEADParameters = function(keyParam, macSize, nonce, aad) {
        this.key = keyParam ? keyParam.key : null;
        this.nonce = nonce;
        this.aad = aad;
      };
      global.Packages.org.bouncycastle.crypto.modes.ChaCha20Poly1305 = function() {
        var _pKey = null, _pNonce = null, _pAad = null;
        return {
          init: function(forEncryption, params) {
            if (params) {
              _pKey = params.key;
              _pNonce = params.nonce;
              _pAad = params.aad;
            }
          },
          processBytes: function(inArr, inOff, len, outArr, outOff) {
            var ct = inArr.slice ? inArr.slice(inOff, inOff + len) : inArr;
            var payload = JSON.stringify({
              keyHex: _bytesToHex(_pKey),
              nonceHex: _bytesToHex(_pNonce),
              ctB64: _bytesToB64(ct),
              aadHex: _bytesToHex(_pAad)
            });
            var raw = sendMessage('__native_chacha20_poly1305_decrypt', payload);
            var arr = [];
            try { arr = JSON.parse(raw); } catch (_) {}
            for (var i = 0; i < arr.length; i++) {
              outArr[outOff + i] = arr[i];
            }
            return arr.length;
          },
          doFinal: function(outArr, outOff) {
            return 0;
          }
        };
      };

      // 10. Packages 双向挂载与顶层全局同步
      global.Packages.java = global.java;
      global.Packages.javax = global.javax;
      global.Cipher = global.javax.crypto.Cipher;
      global.Mac = global.javax.crypto.Mac;
      global.MessageDigest = global.java.security.MessageDigest;
      global.SecretKeySpec = global.javax.crypto.spec.SecretKeySpec;
      global.IvParameterSpec = global.javax.crypto.spec.IvParameterSpec;
      global.GCMParameterSpec = global.javax.crypto.spec.GCMParameterSpec;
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
