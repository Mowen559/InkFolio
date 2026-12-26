import 'dart:typed_data';
import 'package:flutter_js/flutter_js.dart';
import 'package:pointycastle/export.dart';
import 'quickjs_crypto_digest_ffi.dart';
import 'quickjs_direct_ffi_binder.dart';

/// QuickJS 原生 AES-CTR/NoPadding 密码学加速通道
///
/// 在 `QuickJsRuntime2` 中挂载：
/// - `__native_aesCtrInitKey(keyAb) -> int keyId`（会话级缓存已展开轮密钥的 `AESEngine`）
/// - `__native_aesCtrCrypt(keyId, iv0, iv1, iv2, iv3, dataAb) -> Uint8List?`
///   （复用零分配 16B 计数缓冲与 keystream，零 Base64、零 JS 字节码循环）
class QuickJsCryptoFfiBridge {
  QuickJsCryptoFfiBridge._();

  static const int _maxCachedKeys = 64;

  /// 为当前 [jsRuntime] 注册会话隔离的原生 AES-CTR 加速函数
  static void registerChannels(JavascriptRuntime jsRuntime) {
    if (!QuickJsDirectFfiBinder.isSupported(jsRuntime)) return;
    QuickJsCryptoDigestFfi.registerChannels(jsRuntime);

    final engines = <int, ({Uint8List keyCopy, AESEngine engine})>{};
    var nextKeyId = 1;
    final counter = Uint8List(16);
    final keystream = Uint8List(16);

    int findOrCreateKeyId(Uint8List rawKey) {
      for (final entry in engines.entries) {
        final existing = entry.value.keyCopy;
        if (existing.length == rawKey.length && _bytesEqual(existing, rawKey)) {
          return entry.key;
        }
      }
      if (engines.length >= _maxCachedKeys) {
        engines.remove(engines.keys.first);
      }
      final keyCopy = Uint8List.fromList(rawKey);
      final engine = AESEngine()..init(true, KeyParameter(keyCopy));
      final id = nextKeyId++;
      engines[id] = (keyCopy: keyCopy, engine: engine);
      return id;
    }

    QuickJsDirectFfiBinder.bindGlobalFunction(
      jsRuntime,
      '__native_aesCtrInitKey',
      (dynamic rawKey) {
        if (rawKey is! Uint8List) return 0;
        final len = rawKey.length;
        if (len != 16 && len != 24 && len != 32) return 0;
        return findOrCreateKeyId(rawKey);
      },
    );

    QuickJsDirectFfiBinder.bindGlobalFunction(
      jsRuntime,
      '__native_aesCtrCrypt',
      (
        dynamic keyIdRaw,
        dynamic iv0Raw,
        dynamic iv1Raw,
        dynamic iv2Raw,
        dynamic iv3Raw,
        dynamic dataRaw,
      ) {
        final keyId = keyIdRaw is int ? keyIdRaw : (keyIdRaw is num ? keyIdRaw.toInt() : 0);
        final entry = engines[keyId];
        if (entry == null || dataRaw is! Uint8List) return null;
        if (dataRaw.isEmpty) return Uint8List(0);

        _writeBe32(counter, 0, iv0Raw is num ? iv0Raw.toInt() : 0);
        _writeBe32(counter, 4, iv1Raw is num ? iv1Raw.toInt() : 0);
        _writeBe32(counter, 8, iv2Raw is num ? iv2Raw.toInt() : 0);
        _writeBe32(counter, 12, iv3Raw is num ? iv3Raw.toInt() : 0);

        final engine = entry.engine;
        final total = dataRaw.length;
        var pos = 0;
        while (pos < total) {
          engine.processBlock(counter, 0, keystream, 0);
          final rem = total - pos;
          if (rem >= 16) {
            for (var k = 0; k < 16; k++) {
              dataRaw[pos + k] ^= keystream[k];
            }
            pos += 16;
          } else {
            for (var k = 0; k < rem; k++) {
              dataRaw[pos + k] ^= keystream[k];
            }
            pos += rem;
          }
          for (var bi = 15; bi >= 0; bi--) {
            final v = (counter[bi] + 1) & 0xff;
            counter[bi] = v;
            if (v != 0) break;
          }
        }
        return dataRaw;
      },
    );
  }

  static void _writeBe32(Uint8List out, int offset, int v) {
    out[offset] = (v >> 24) & 0xff;
    out[offset + 1] = (v >> 16) & 0xff;
    out[offset + 2] = (v >> 8) & 0xff;
    out[offset + 3] = v & 0xff;
  }

  static bool _bytesEqual(Uint8List a, Uint8List b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
