import 'dart:typed_data';
import 'package:flutter_js/flutter_js.dart';
import 'crypto/hiker_crypto_algorithms.dart';
import 'crypto/hiker_crypto_channels.dart';
import 'crypto/hiker_crypto_java_cipher_shim.dart';
import 'crypto/hiker_crypto_js_primitives_shim.dart';

/// 海阔视界跨平台加密解密原生桥接中枢 (HikerCryptoBridge)
///
/// 封装 MD5、SHA1/256、Base64、AES(ECB/PKCS7)、RSA 原生算法与 QuickJS 运行时通道。
class HikerCryptoBridge {
  static String md5Hex(String input) => HikerCryptoAlgorithms.md5Hex(input);

  static String sha1Hex(String input) => HikerCryptoAlgorithms.sha1Hex(input);

  static String sha256Hex(String input) =>
      HikerCryptoAlgorithms.sha256Hex(input);

  static String base64Encode(String input) =>
      HikerCryptoAlgorithms.base64Encode(input);

  static String base64Decode(String input) =>
      HikerCryptoAlgorithms.base64Decode(input);

  static Uint8List? padHikerAesKey(String key) =>
      HikerCryptoAlgorithms.padHikerAesKey(key);

  static String hikerAesEncode(String key, String value) =>
      HikerCryptoAlgorithms.hikerAesEncode(key, value);

  static String hikerAesDecode(String key, String value) =>
      HikerCryptoAlgorithms.hikerAesDecode(key, value);

  static String formatRsaPemKey(String rawKey, {bool isPrivate = false}) =>
      HikerCryptoAlgorithms.formatRsaPemKey(rawKey, isPrivate: isPrivate);

  static String hikerRsaEncrypt(String data, String key,
          {Map<String, dynamic>? options}) =>
      HikerCryptoAlgorithms.hikerRsaEncrypt(data, key, options: options);

  static String hikerRsaDecrypt(String data, String key,
          {Map<String, dynamic>? options}) =>
      HikerCryptoAlgorithms.hikerRsaDecrypt(data, key, options: options);

  static Map<String, dynamic> ecdhGenerateKeyPair() =>
      HikerCryptoAlgorithms.ecdhGenerateKeyPair();

  static Map<String, dynamic> ecdhComputeSecret(
          String privHex, String serverPubB64) =>
      HikerCryptoAlgorithms.ecdhComputeSecret(privHex, serverPubB64);

  static List<int> aesGcmEncrypt({
    required Uint8List key,
    required Uint8List iv,
    required Uint8List plaintext,
    Uint8List? aad,
  }) =>
      HikerCryptoAlgorithms.aesGcmEncrypt(
        key: key,
        iv: iv,
        plaintext: plaintext,
        aad: aad,
      );

  static List<int> aesGcmDecrypt({
    required Uint8List key,
    required Uint8List iv,
    required Uint8List ciphertextWithTag,
    Uint8List? aad,
  }) =>
      HikerCryptoAlgorithms.aesGcmDecrypt(
        key: key,
        iv: iv,
        ciphertextWithTag: ciphertextWithTag,
        aad: aad,
      );

  static List<int> chacha20Poly1305Encrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List plaintext,
    Uint8List? aad,
  }) =>
      HikerCryptoAlgorithms.chacha20Poly1305Encrypt(
        key: key,
        nonce: nonce,
        plaintext: plaintext,
        aad: aad,
      );

  static List<int> chacha20Poly1305Decrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List ciphertextWithTag,
    Uint8List? aad,
  }) =>
      HikerCryptoAlgorithms.chacha20Poly1305Decrypt(
        key: key,
        nonce: nonce,
        ciphertextWithTag: ciphertextWithTag,
        aad: aad,
      );

  /// 注册原生加密通道到 QuickJS 运行时
  static void registerChannels(JavascriptRuntime jsRuntime) =>
      HikerCryptoChannels.register(jsRuntime);

  /// 生成 JavaScript 层的加密解密垫片代码
  static String getJsCryptoShim() {
    return '${HikerCryptoJsPrimitivesShim.build()}\n${HikerCryptoJavaCipherShim.build()}';
  }
}
