import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto;
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/foundation.dart';
import 'package:pointycastle/export.dart' as pc;

/// 海阔视界原生密码学算法实现（MD5/SHA/Base64/AES/RSA/ECDH/ChaCha20）
class HikerCryptoAlgorithms {
  HikerCryptoAlgorithms._();

  static String md5Hex(String input) =>
      crypto.md5.convert(utf8.encode(input)).toString();

  static String sha1Hex(String input) =>
      crypto.sha1.convert(utf8.encode(input)).toString();

  static String sha256Hex(String input) =>
      crypto.sha256.convert(utf8.encode(input)).toString();

  static String base64Encode(String input) => base64.encode(utf8.encode(input));

  static String base64Decode(String input) {
    try {
      var clean = input
          .replaceAll(RegExp(r'\s+'), '')
          .replaceAll('-', '+')
          .replaceAll('_', '/')
          .replaceAll(RegExp(r'[^A-Za-z0-9+/=]'), '');
      if (clean.isEmpty) return '';
      final mod = clean.length % 4;
      if (mod != 0) clean = clean.padRight(clean.length + (4 - mod), '=');
      return utf8.decode(base64.decode(clean), allowMalformed: true);
    } catch (_) {
      return '';
    }
  }

  /// 补齐 AES 32位密钥 (对齐海阔 Android 原生 JSEngine.java)
  static Uint8List? padHikerAesKey(String key) {
    final src = utf8.encode(key);
    if (src.length > 32) return null;
    final target = Uint8List(32)..fillRange(0, 32, 0x30);
    target.setRange(0, src.length, src);
    return target;
  }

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

  static String formatRsaPemKey(String rawKey, {bool isPrivate = false}) {
    final cleaned = rawKey.replaceAll(RegExp(r'\s+'), '');
    final type = isPrivate ? 'PRIVATE KEY' : 'PUBLIC KEY';
    final lines = RegExp(r'.{1,64}')
        .allMatches(cleaned)
        .map((m) => m.group(0)!)
        .join('\n');
    return '-----BEGIN $type-----\n$lines\n-----END $type-----';
  }

  static String hikerRsaEncrypt(String data, String key,
      {String? dataB64, Map<String, dynamic>? options}) {
    if ((data.isEmpty && (dataB64 == null || dataB64.isEmpty)) || key.isEmpty) return '';
    try {
      final parser = enc.RSAKeyParser();
      final pem = formatRsaPemKey(key, isPrivate: false);
      final publicKey = parser.parse(pem) as pc.RSAPublicKey;
      final encrypter = enc.Encrypter(
        enc.RSA(publicKey: publicKey, encoding: enc.RSAEncoding.PKCS1),
      );

      final bytes = (dataB64 != null && dataB64.isNotEmpty)
          ? base64.decode(dataB64)
          : utf8.encode(data);
      final modulusBytes = (publicKey.modulus!.bitLength + 7) ~/ 8;
      final maxBlock = (modulusBytes > 11) ? (modulusBytes - 11) : 117;

      final out = BytesBuilder(copy: false);
      for (int offset = 0; offset < bytes.length; offset += maxBlock) {
        final end =
            (offset + maxBlock < bytes.length) ? (offset + maxBlock) : bytes.length;
        final chunk =
            Uint8List.sublistView(Uint8List.fromList(bytes), offset, end);
        out.add(encrypter.encryptBytes(chunk).bytes);
      }
      return base64.encode(out.takeBytes());
    } catch (e) {
      debugPrint('[HikerCryptoBridge] rsaEncrypt error: $e');
      return '';
    }
  }

  static String hikerRsaDecrypt(String data, String key,
      {Map<String, dynamic>? options}) {
    if (data.isEmpty || key.isEmpty) return '';
    try {
      final parser = enc.RSAKeyParser();
      final pem = formatRsaPemKey(key, isPrivate: true);
      final privateKey = parser.parse(pem) as pc.RSAPrivateKey;
      final encrypter = enc.Encrypter(
        enc.RSA(privateKey: privateKey, encoding: enc.RSAEncoding.PKCS1),
      );

      final cipherBytes = base64.decode(data);
      final modulusBytes = (privateKey.modulus!.bitLength + 7) ~/ 8;
      final maxBlock = modulusBytes > 0 ? modulusBytes : 128;

      final out = BytesBuilder(copy: false);
      for (int offset = 0; offset < cipherBytes.length; offset += maxBlock) {
        final end = (offset + maxBlock < cipherBytes.length)
            ? (offset + maxBlock)
            : cipherBytes.length;
        final chunk = Uint8List.sublistView(cipherBytes, offset, end);
        out.add(encrypter.decryptBytes(enc.Encrypted(chunk)));
      }
      return utf8.decode(out.takeBytes(), allowMalformed: true);
    } catch (e) {
      debugPrint('[HikerCryptoBridge] rsaDecrypt error: $e');
      return '';
    }
  }

  static Uint8List _bigIntTo32Bytes(BigInt number) {
    var hex = number.toRadixString(16);
    if (hex.length % 2 != 0) hex = '0$hex';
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

  static Uint8List hexToUint8List(String hex) {
    final clean = hex.replaceAll(RegExp(r'\s+'), '');
    final len = clean.length ~/ 2;
    final bytes = Uint8List(len);
    for (int i = 0; i < len; i++) {
      bytes[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return bytes;
  }

  static Map<String, dynamic> ecdhGenerateKeyPair() {
    final domain = pc.ECDomainParameters('secp256r1');
    final secureRandom = pc.FortunaRandom()
      ..seed(
        pc.KeyParameter(
          Uint8List.fromList(
              List.generate(32, (_) => Random.secure().nextInt(256))),
        ),
      );
    final keyGen = pc.ECKeyGenerator()
      ..init(pc.ParametersWithRandom(
          pc.ECKeyGeneratorParameters(domain), secureRandom));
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

  static Map<String, dynamic> ecdhComputeSecret(
      String privHex, String serverPubB64) {
    final domain = pc.ECDomainParameters('secp256r1');
    final privKey = pc.ECPrivateKey(BigInt.parse(privHex, radix: 16), domain);

    final serverBytes =
        base64.decode(serverPubB64.replaceAll(RegExp(r'\s+'), ''));
    if (serverBytes.length < 65) {
      throw ArgumentError(
          'Invalid server public key length: ${serverBytes.length}');
    }

    final xHex = serverBytes
        .sublist(1, 33)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final yHex = serverBytes
        .sublist(33, 65)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final serverPoint = domain.curve
        .createPoint(BigInt.parse(xHex, radix: 16), BigInt.parse(yHex, radix: 16));
    final serverPubKey = pc.ECPublicKey(serverPoint, domain);

    final agreement = pc.ECDHBasicAgreement()..init(privKey);
    final secretBytes = _bigIntTo32Bytes(agreement.calculateAgreement(serverPubKey));
    return {
      'secretHex':
          secretBytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      'secretBytes': List<int>.from(secretBytes),
    };
  }

  static List<int> aesGcmEncrypt({
    required Uint8List key,
    required Uint8List iv,
    required Uint8List plaintext,
    Uint8List? aad,
  }) {
    final cipher = pc.GCMBlockCipher(pc.AESEngine())
      ..init(
          true, pc.AEADParameters(pc.KeyParameter(key), 128, iv, aad ?? Uint8List(0)));
    return List<int>.from(cipher.process(plaintext));
  }

  static List<int> aesGcmDecrypt({
    required Uint8List key,
    required Uint8List iv,
    required Uint8List ciphertextWithTag,
    Uint8List? aad,
  }) {
    final cipher = pc.GCMBlockCipher(pc.AESEngine())
      ..init(false,
          pc.AEADParameters(pc.KeyParameter(key), 128, iv, aad ?? Uint8List(0)));
    return List<int>.from(cipher.process(ciphertextWithTag));
  }

  static Uint8List _fitLength(Uint8List src, int targetLen) {
    if (src.length == targetLen) return src;
    final padded = Uint8List(targetLen);
    if (src.length > targetLen) {
      padded.setRange(0, targetLen, src.sublist(0, targetLen));
    } else {
      padded.setRange(0, src.length, src);
    }
    return padded;
  }

  static List<int> chacha20Poly1305Encrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List plaintext,
    Uint8List? aad,
  }) {
    final encipher = pc.ChaCha20Poly1305(pc.ChaCha7539Engine(), pc.Poly1305())
      ..init(
        true,
        pc.AEADParameters(
          pc.KeyParameter(_fitLength(key, 32)),
          128,
          _fitLength(nonce, 12),
          aad ?? Uint8List(0),
        ),
      );
    final out = Uint8List(plaintext.length + 16);
    final len = encipher.processBytes(plaintext, 0, plaintext.length, out, 0);
    encipher.doFinal(out, len);
    return List<int>.from(out);
  }

  static List<int> chacha20Poly1305Decrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List ciphertextWithTag,
    Uint8List? aad,
  }) {
    final decipher = pc.ChaCha20Poly1305(pc.ChaCha7539Engine(), pc.Poly1305())
      ..init(
        false,
        pc.AEADParameters(
          pc.KeyParameter(_fitLength(key, 32)),
          128,
          _fitLength(nonce, 12),
          aad ?? Uint8List(0),
        ),
      );
    final outLen =
        ciphertextWithTag.length > 16 ? ciphertextWithTag.length - 16 : 0;
    final decrypted = Uint8List(outLen);
    final dLen = decipher.processBytes(
        ciphertextWithTag, 0, ciphertextWithTag.length, decrypted, 0);
    decipher.doFinal(decrypted, dLen);
    return List<int>.from(decrypted);
  }
}
