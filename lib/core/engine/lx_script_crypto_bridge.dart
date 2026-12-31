import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_js/flutter_js.dart';
import 'package:pointycastle/export.dart' as pc;

/// 洛雪音乐源 (LX Music v2) 沙箱同步加密与压缩桥接（纯 base64 通道，零 async FFI 风险）
class LxScriptCryptoBridge {
  LxScriptCryptoBridge._();

  static final Random _secureRandom = Random.secure();

  static void register(JavascriptRuntime rt) {
    rt.onMessage('audioMd5', (dynamic args) {
      return md5.convert(utf8.encode('${args ?? ''}')).toString();
    });

    rt.onMessage('audioMd5B64', (dynamic args) {
      try {
        final raw = base64Decode('${args ?? ''}');
        return md5.convert(raw).toString();
      } catch (_) {
        return '';
      }
    });

    rt.onMessage('audioRandomBytes', (dynamic args) {
      final n = (int.tryParse('${args ?? 16}') ?? 16).clamp(1, 1024);
      final bytes = Uint8List.fromList(List<int>.generate(n, (_) => _secureRandom.nextInt(256)));
      return base64Encode(bytes);
    });

    rt.onMessage('audioAesEncrypt', (dynamic args) {
      try {
        final map = args is Map ? Map<String, dynamic>.from(args) : jsonDecode('$args') as Map<String, dynamic>;
        final data = base64Decode('${map['dataB64'] ?? ''}');
        final keyBytes = base64Decode('${map['keyB64'] ?? ''}');
        final ivRaw = '${map['ivB64'] ?? ''}';
        final modeStr = '${map['mode'] ?? 'aes-128-ecb'}'.toLowerCase();

        final key = enc.Key(Uint8List.fromList(keyBytes));
        final aesMode = modeStr.contains('ecb') ? enc.AESMode.ecb : enc.AESMode.cbc;
        final padding = modeStr.contains('nopad') ? null : 'PKCS7';
        final encrypter = enc.Encrypter(enc.AES(key, mode: aesMode, padding: padding));
        final iv = (aesMode == enc.AESMode.ecb || ivRaw.isEmpty)
            ? enc.IV.fromLength(16)
            : enc.IV(Uint8List.fromList(base64Decode(ivRaw)));
        final encrypted = encrypter.encryptBytes(data, iv: iv);
        return encrypted.base64;
      } catch (_) {
        return '';
      }
    });

    rt.onMessage('audioRsaEncrypt', (dynamic args) {
      try {
        final map = args is Map ? Map<String, dynamic>.from(args) : jsonDecode('$args') as Map<String, dynamic>;
        final data = base64Decode('${map['dataB64'] ?? ''}');
        final pem = '${map['key'] ?? ''}'.trim();
        if (pem.isEmpty) return '';
        final parsed = enc.RSAKeyParser().parse(pem);
        if (parsed is! pc.RSAPublicKey) return '';
        final engine = pc.RSAEngine()..init(true, pc.PublicKeyParameter<pc.RSAPublicKey>(parsed));
        final blockSize = (parsed.modulus!.bitLength + 7) ~/ 8;
        final padded = Uint8List(blockSize);
        if (data.length <= blockSize) {
          padded.setRange(blockSize - data.length, blockSize, data);
        } else {
          padded.setRange(0, blockSize, data.sublist(0, blockSize));
        }
        return base64Encode(engine.process(padded));
      } catch (_) {
        return '';
      }
    });

    rt.onMessage('audioZlibDeflate', (dynamic args) {
      try {
        final raw = base64Decode('${args ?? ''}');
        return base64Encode(zlib.encode(raw));
      } catch (_) {
        return '';
      }
    });

    rt.onMessage('audioZlibInflate', (dynamic args) {
      try {
        final raw = base64Decode('${args ?? ''}');
        return base64Encode(zlib.decode(raw));
      } catch (_) {
        return '';
      }
    });
  }
}
