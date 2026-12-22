import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_js/flutter_js.dart';
import '../sandbox/crypto/hiker_crypto_algorithms.dart';
import 'quickjs_direct_ffi_binder.dart';

/// QuickJS 原生摘要 / 基础编解码 / Hiker AES Direct FFI 通道
///
/// 绕过 JS 字节码循环与 `sendMessage` JSON 往返，为 Android 与 PC 提供原生摘要、
/// Base64 与 Hiker 标准 AES 加解密加速。
class QuickJsCryptoDigestFfi {
  QuickJsCryptoDigestFfi._();

  static crypto.Hash _resolveHash(String algo) {
    final norm = algo.replaceAll('-', '').trim().toUpperCase();
    switch (norm) {
      case 'SHA1':
        return crypto.sha1;
      case 'SHA256':
        return crypto.sha256;
      case 'SHA384':
        return crypto.sha384;
      case 'SHA512':
        return crypto.sha512;
      default:
        return crypto.md5;
    }
  }

  static List<int> _toBytes(dynamic raw) {
    if (raw is Uint8List) return raw;
    if (raw is List) return raw.map((e) => (e as num).toInt() & 0xff).toList();
    return utf8.encode(raw?.toString() ?? '');
  }

  static void registerChannels(JavascriptRuntime jsRuntime) {
    if (!QuickJsDirectFfiBinder.isSupported(jsRuntime)) return;

    QuickJsDirectFfiBinder.bindGlobalFunction(
      jsRuntime,
      '__native_ffi_digestHex',
      (dynamic algoRaw, dynamic inputRaw) {
        final hash = _resolveHash(algoRaw?.toString() ?? 'MD5');
        return hash.convert(_toBytes(inputRaw)).toString();
      },
    );

    QuickJsDirectFfiBinder.bindGlobalFunction(
      jsRuntime,
      '__native_ffi_digestBytes',
      (dynamic algoRaw, dynamic inputRaw) {
        final hash = _resolveHash(algoRaw?.toString() ?? 'MD5');
        return Uint8List.fromList(hash.convert(_toBytes(inputRaw)).bytes);
      },
    );

    QuickJsDirectFfiBinder.bindGlobalFunction(
      jsRuntime,
      '__native_ffi_aesEncode',
      (dynamic keyRaw, dynamic valRaw) => HikerCryptoAlgorithms.hikerAesEncode(
        keyRaw?.toString() ?? '',
        valRaw?.toString() ?? '',
      ),
    );

    QuickJsDirectFfiBinder.bindGlobalFunction(
      jsRuntime,
      '__native_ffi_aesDecode',
      (dynamic keyRaw, dynamic valRaw) => HikerCryptoAlgorithms.hikerAesDecode(
        keyRaw?.toString() ?? '',
        valRaw?.toString() ?? '',
      ),
    );

    QuickJsDirectFfiBinder.bindGlobalFunction(
      jsRuntime,
      '__native_ffi_base64Encode',
      (dynamic valRaw) => HikerCryptoAlgorithms.base64Encode(
        valRaw?.toString() ?? '',
      ),
    );

    QuickJsDirectFfiBinder.bindGlobalFunction(
      jsRuntime,
      '__native_ffi_base64Decode',
      (dynamic valRaw) => HikerCryptoAlgorithms.base64Decode(
        valRaw?.toString() ?? '',
      ),
    );
  }
}
