import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:pointycastle/export.dart';
import '../database/app_database.dart';
import 'cloud_auth_vault_store.dart';

/// DPoP-like 设备持有证明签名器 (对齐网关 DeviceProofVerifier 与桌面端 device-identity.ts)
///
/// 使用 NIST P-256 (secp256r1) 持久化密钥对：
/// - 公钥导出为标准 X.509 SubjectPublicKeyInfo (SPKI) DER Base64
/// - 请求签名采用 SHA256withECDSA (RFC 6979) 并编码为 ASN.1 DER Base64
class DeviceProofSigner {
  static final DeviceProofSigner instance = DeviceProofSigner._internal();
  factory DeviceProofSigner() => instance;
  DeviceProofSigner._internal();

  static const String _storageKey = 'cloud_device_ec_keypair';
  static final ECDomainParameters _curve = ECCurve_secp256r1();

  /// X.509 SPKI DER 头部（EC publicKey + prime256v1 + BIT STRING 66 bytes）
  static const List<int> _p256SpkiPrefix = <int>[
    0x30, 0x59,
    0x30, 0x13,
    0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
    0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07,
    0x03, 0x42, 0x00,
  ];

  ECPrivateKey? _privateKey;
  ECPublicKey? _publicKey;
  String? _cachedPublicKeyBase64;

  /// 测试/重置辅助：清空内存缓存
  @visibleForTesting
  void resetMemoryCache() {
    _privateKey = null;
    _publicKey = null;
    _cachedPublicKeyBase64 = null;
  }

  /// 获取或生成持久化的标准 X.509 SPKI Base64 公钥
  Future<String> getPublicKeyBase64({bool persist = true}) async {
    await _ensureKeyPair(persist: persist);
    return _cachedPublicKeyBase64!;
  }

  /// 为受保护云端请求生成完整的 Authorization + DPoP 设备证明请求头
  Future<Map<String, String>> buildAuthHeaders({
    required String method,
    required String path,
    required String accessToken,
    bool persist = true,
  }) async {
    final normalizedPath = path.split('?').first;
    final tokenBinding = extractTokenBinding(accessToken, normalizedPath);
    if (tokenBinding == null || tokenBinding.isEmpty) {
      return {'Authorization': 'Bearer $accessToken'};
    }

    await _ensureKeyPair(persist: persist);
    final timestamp = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    final nonce = _generateNonce();
    final canonical =
        '${method.toUpperCase()}\n$normalizedPath\n$timestamp\n$nonce\n$tokenBinding';
    final proof = signPayloadBase64(canonical);

    return {
      'Authorization': 'Bearer $accessToken',
      'X-Device-Public-Key': _cachedPublicKeyBase64!,
      'X-Device-Timestamp': timestamp,
      'X-Device-Nonce': nonce,
      'X-Device-Proof': proof,
    };
  }

  /// 使用当前设备私钥对原文执行 SHA256withECDSA 签名并输出 ASN.1 DER Base64
  @visibleForTesting
  String signPayloadBase64(String payload) {
    final priv = _privateKey;
    if (priv == null) {
      throw StateError('设备 ECDSA 私钥尚未初始化');
    }
    final signer = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64));
    signer.init(true, PrivateKeyParameter<ECPrivateKey>(priv));
    final sig = signer.generateSignature(Uint8List.fromList(utf8.encode(payload)))
        as ECSignature;
    return base64Encode(_encodeDerSignature(sig.r, sig.s));
  }

  /// 本地验签（供单元测试校验签名与 SPKI 编码自洽性）
  @visibleForTesting
  bool verifyPayloadBase64(String payload, String derSignatureBase64) {
    final pub = _publicKey;
    if (pub == null) return false;
    final der = base64Decode(derSignatureBase64);
    final parsed = _decodeDerSignature(der);
    if (parsed == null) return false;
    final verifier = ECDSASigner(SHA256Digest(), null);
    verifier.init(false, PublicKeyParameter<ECPublicKey>(pub));
    return verifier.verifySignature(
      Uint8List.fromList(utf8.encode(payload)),
      ECSignature(parsed.$1, parsed.$2),
    );
  }

  /// 从 JWT 提取绑定声明（刷新接口用 sid，其余接口用 jti）
  static String? extractTokenBinding(String accessToken, String path) {
    final parts = accessToken.split('.');
    if (parts.length < 2) return null;
    try {
      final normalized = base64Url.normalize(parts[1]);
      final jsonStr = utf8.decode(base64Url.decode(normalized));
      final claims = jsonDecode(jsonStr);
      if (claims is! Map) return null;
      final key = path == '/api/v1/auth/refresh' ? 'sid' : 'jti';
      return claims[key]?.toString();
    } catch (_) {
      return null;
    }
  }

  Future<void> _ensureKeyPair({bool persist = true}) async {
    if (_privateKey != null && _publicKey != null && _cachedPublicKeyBase64 != null) {
      return;
    }

    if (persist) {
      try {
        final raw = await AppDatabase.instance.getVar(_storageKey);
        if (raw != null && raw.isNotEmpty && _tryDeserializeKeyPair(raw)) {
          await CloudAuthVaultStore.instance.writeEntries({_storageKey: raw});
          return;
        }
      } catch (e) {
        debugPrint('[DeviceProofSigner] 读取 SQLite ECDSA 密钥异常，尝试从保险箱恢复: $e');
      }
      try {
        final vaultRaw = await CloudAuthVaultStore.instance.readKey(_storageKey);
        if (vaultRaw != null && vaultRaw.isNotEmpty && _tryDeserializeKeyPair(vaultRaw)) {
          try {
            await AppDatabase.instance.putVar(_storageKey, vaultRaw);
          } catch (_) {}
          return;
        }
      } catch (e) {
        debugPrint('[DeviceProofSigner] 读取保险箱 ECDSA 密钥异常: $e');
      }
    }

    final generated = _generateKeyPair();
    _privateKey = generated.$1;
    _publicKey = generated.$2;
    _cachedPublicKeyBase64 = _encodeSpkiPublicKeyBase64(_publicKey!);

    if (persist) {
      final payload = jsonEncode({
        'd': _privateKey!.d!.toRadixString(16),
        'x': _publicKey!.Q!.x!.toBigInteger()!.toRadixString(16),
        'y': _publicKey!.Q!.y!.toBigInteger()!.toRadixString(16),
      });
      try {
        await AppDatabase.instance.putVar(_storageKey, payload);
      } catch (e) {
        debugPrint('[DeviceProofSigner] 持久化 ECDSA 密钥至 SQLite 异常: $e');
      }
      await CloudAuthVaultStore.instance.writeEntries({_storageKey: payload});
    }
  }

  bool _tryDeserializeKeyPair(String raw) {
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return false;
      final dHex = map['d']?.toString();
      final xHex = map['x']?.toString();
      final yHex = map['y']?.toString();
      if (dHex == null || xHex == null || yHex == null) return false;
      final d = BigInt.parse(dHex, radix: 16);
      final x = BigInt.parse(xHex, radix: 16);
      final y = BigInt.parse(yHex, radix: 16);
      final q = _curve.curve.createPoint(x, y);
      _privateKey = ECPrivateKey(d, _curve);
      _publicKey = ECPublicKey(q, _curve);
      _cachedPublicKeyBase64 = _encodeSpkiPublicKeyBase64(_publicKey!);
      return true;
    } catch (_) {
      return false;
    }
  }

  (ECPrivateKey, ECPublicKey) _generateKeyPair() {
    final secureRandom = FortunaRandom();
    final rng = math.Random.secure();
    final seed = Uint8List.fromList(List<int>.generate(32, (_) => rng.nextInt(256)));
    secureRandom.seed(KeyParameter(seed));

    final keyGen = ECKeyGenerator()
      ..init(ParametersWithRandom(ECKeyGeneratorParameters(_curve), secureRandom));
    final pair = keyGen.generateKeyPair();
    return (pair.privateKey as ECPrivateKey, pair.publicKey as ECPublicKey);
  }

  static String _encodeSpkiPublicKeyBase64(ECPublicKey publicKey) {
    final xBytes = _bigIntToFixedBytes(publicKey.Q!.x!.toBigInteger()!, 32);
    final yBytes = _bigIntToFixedBytes(publicKey.Q!.y!.toBigInteger()!, 32);
    final spki = Uint8List(_p256SpkiPrefix.length + 1 + 64);
    spki.setRange(0, _p256SpkiPrefix.length, _p256SpkiPrefix);
    spki[_p256SpkiPrefix.length] = 0x04;
    spki.setRange(_p256SpkiPrefix.length + 1, _p256SpkiPrefix.length + 33, xBytes);
    spki.setRange(_p256SpkiPrefix.length + 33, spki.length, yBytes);
    return base64Encode(spki);
  }

  static Uint8List _bigIntToFixedBytes(BigInt value, int length) {
    final result = Uint8List(length);
    var v = value;
    for (var i = length - 1; i >= 0; i--) {
      result[i] = (v & BigInt.from(0xFF)).toInt();
      v = v >> 8;
    }
    return result;
  }

  static List<int> _encodeDerInteger(BigInt value) {
    var hex = value.toRadixString(16);
    if (hex.length.isOdd) hex = '0$hex';
    final bytes = <int>[
      for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16),
    ];
    while (bytes.length > 1 && bytes[0] == 0) {
      bytes.removeAt(0);
    }
    if ((bytes[0] & 0x80) != 0) {
      bytes.insert(0, 0x00);
    }
    return [0x02, bytes.length, ...bytes];
  }

  static Uint8List _encodeDerSignature(BigInt r, BigInt s) {
    final rPart = _encodeDerInteger(r);
    final sPart = _encodeDerInteger(s);
    final seqLen = rPart.length + sPart.length;
    return Uint8List.fromList([0x30, seqLen, ...rPart, ...sPart]);
  }

  static (BigInt, BigInt)? _decodeDerSignature(Uint8List der) {
    if (der.length < 8 || der[0] != 0x30) return null;
    var pos = 2;
    if (der[pos] != 0x02) return null;
    final rLen = der[pos + 1];
    pos += 2;
    if (pos + rLen >= der.length) return null;
    final r = _bytesToBigInt(der.sublist(pos, pos + rLen));
    pos += rLen;
    if (der[pos] != 0x02) return null;
    final sLen = der[pos + 1];
    pos += 2;
    if (pos + sLen > der.length) return null;
    final s = _bytesToBigInt(der.sublist(pos, pos + sLen));
    return (r, s);
  }

  static BigInt _bytesToBigInt(List<int> bytes) {
    var result = BigInt.zero;
    for (final b in bytes) {
      result = (result << 8) | BigInt.from(b);
    }
    return result;
  }

  static String _generateNonce() {
    final rng = math.Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}
