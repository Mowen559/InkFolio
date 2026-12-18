import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import 'hiker_crypto_algorithms.dart';
import '../../bridge/quickjs_crypto_ffi_bridge.dart';

/// QuickJS 原生密码学通道注册器
class HikerCryptoChannels {
  HikerCryptoChannels._();

  static void register(JavascriptRuntime jsRuntime) {
    QuickJsCryptoFfiBridge.registerChannels(jsRuntime);
    jsRuntime.onMessage('__native_md5', (dynamic args) {
      return HikerCryptoAlgorithms.md5Hex(args?.toString() ?? '');
    });

    jsRuntime.onMessage('__native_sha1', (dynamic args) {
      return HikerCryptoAlgorithms.sha1Hex(args?.toString() ?? '');
    });

    jsRuntime.onMessage('__native_sha256', (dynamic args) {
      return HikerCryptoAlgorithms.sha256Hex(args?.toString() ?? '');
    });

    jsRuntime.onMessage('__native_base64Encode', (dynamic args) {
      final raw = (args is Map && args.containsKey('v'))
          ? (args['v']?.toString() ?? '')
          : (args?.toString() ?? '');
      return HikerCryptoAlgorithms.base64Encode(raw);
    });

    jsRuntime.onMessage('__native_base64Decode', (dynamic args) {
      final raw = (args is Map && args.containsKey('v'))
          ? (args['v']?.toString() ?? '')
          : (args?.toString() ?? '');
      return HikerCryptoAlgorithms.base64Decode(raw);
    });

    jsRuntime.onMessage('__native_aesEncode', (dynamic args) {
      final map = _safeMap(args);
      if (map == null) return '';
      return HikerCryptoAlgorithms.hikerAesEncode(
        map['key']?.toString() ?? '',
        map['value']?.toString() ?? '',
      );
    });

    jsRuntime.onMessage('__native_aesDecode', (dynamic args) {
      final map = _safeMap(args);
      if (map == null) return '';
      return HikerCryptoAlgorithms.hikerAesDecode(
        map['key']?.toString() ?? '',
        map['value']?.toString() ?? '',
      );
    });

    jsRuntime.onMessage('__native_rsaEncrypt', (dynamic args) {
      final map = _safeMap(args);
      if (map == null) return '';
      return HikerCryptoAlgorithms.hikerRsaEncrypt(
        map['data']?.toString() ?? '',
        map['key']?.toString() ?? '',
        dataB64: map['dataB64']?.toString(),
        options:
            map['options'] is Map ? Map<String, dynamic>.from(map['options']) : null,
      );
    });

    jsRuntime.onMessage('__native_rsaDecrypt', (dynamic args) {
      final map = _safeMap(args);
      if (map == null) return '';
      return HikerCryptoAlgorithms.hikerRsaDecrypt(
        map['data']?.toString() ?? '',
        map['key']?.toString() ?? '',
        options:
            map['options'] is Map ? Map<String, dynamic>.from(map['options']) : null,
      );
    });

    jsRuntime.onMessage('__native_ecdh_generateKeyPair', (dynamic args) {
      try {
        return jsonEncode(HikerCryptoAlgorithms.ecdhGenerateKeyPair());
      } catch (e) {
        debugPrint('[HikerCryptoBridge] ecdhGenerateKeyPair err: $e');
        return '{}';
      }
    });

    jsRuntime.onMessage('__native_ecdh_computeSecret', (dynamic args) {
      try {
        final map = _safeMap(args);
        if (map == null) return '{}';
        return jsonEncode(HikerCryptoAlgorithms.ecdhComputeSecret(
          map['privateKeyHex']?.toString() ?? '',
          map['serverPubB64']?.toString() ?? '',
        ));
      } catch (e) {
        debugPrint('[HikerCryptoBridge] ecdhComputeSecret err: $e');
        return '{}';
      }
    });

    jsRuntime.onMessage('__native_aes_gcm_encrypt', (dynamic args) {
      return _runAeadChannel(
        args,
        ivKey: 'ivHex',
        dataAltKey: 'ptB64',
        label: 'aesGcmEncrypt',
        op: (key, iv, data, aad) => HikerCryptoAlgorithms.aesGcmEncrypt(
          key: key,
          iv: iv,
          plaintext: data,
          aad: aad,
        ),
      );
    });

    jsRuntime.onMessage('__native_aes_gcm_decrypt', (dynamic args) {
      return _runAeadChannel(
        args,
        ivKey: 'ivHex',
        dataAltKey: 'ctB64',
        label: 'aesGcmDecrypt',
        op: (key, iv, data, aad) => HikerCryptoAlgorithms.aesGcmDecrypt(
          key: key,
          iv: iv,
          ciphertextWithTag: data,
          aad: aad,
        ),
      );
    });

    jsRuntime.onMessage('__native_chacha20_poly1305_encrypt', (dynamic args) {
      return _runAeadChannel(
        args,
        ivKey: 'nonceHex',
        dataAltKey: 'ptB64',
        label: 'chacha20Poly1305Encrypt',
        op: (key, nonce, data, aad) =>
            HikerCryptoAlgorithms.chacha20Poly1305Encrypt(
          key: key,
          nonce: nonce,
          plaintext: data,
          aad: aad,
        ),
      );
    });

    jsRuntime.onMessage('__native_chacha20_poly1305_decrypt', (dynamic args) {
      return _runAeadChannel(
        args,
        ivKey: 'nonceHex',
        dataAltKey: 'ctB64',
        label: 'chacha20Poly1305Decrypt',
        op: (key, nonce, data, aad) =>
            HikerCryptoAlgorithms.chacha20Poly1305Decrypt(
          key: key,
          nonce: nonce,
          ciphertextWithTag: data,
          aad: aad,
        ),
      );
    });
  }

  static String _runAeadChannel(
    dynamic args, {
    required String ivKey,
    required String dataAltKey,
    required String label,
    required List<int> Function(
      Uint8List key,
      Uint8List iv,
      Uint8List data,
      Uint8List? aad,
    ) op,
  }) {
    try {
      final map = _safeMap(args);
      if (map == null) return '[]';
      final keyBytes =
          HikerCryptoAlgorithms.hexToUint8List(map['keyHex']?.toString() ?? '');
      final ivBytes =
          HikerCryptoAlgorithms.hexToUint8List(map[ivKey]?.toString() ?? '');
      final dataB64 = (map['dataB64'] ?? map[dataAltKey])?.toString() ?? '';
      final dataBytes = Uint8List.fromList(base64.decode(dataB64));
      final aadHex = map['aadHex']?.toString();
      final aadBytes = aadHex != null && aadHex.isNotEmpty
          ? HikerCryptoAlgorithms.hexToUint8List(aadHex)
          : null;
      return jsonEncode(op(keyBytes, ivBytes, dataBytes, aadBytes));
    } catch (e) {
      debugPrint('[HikerCryptoBridge] $label err: $e');
      return '[]';
    }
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
