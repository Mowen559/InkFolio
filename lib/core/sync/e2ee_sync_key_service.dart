import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:pointycastle/export.dart';
import '../database/app_database.dart';

/// 端到端解密失败异常（密钥错误或密文被篡改）
class E2eeDecryptException implements Exception {
  final String message;
  const E2eeDecryptException(this.message);
  @override
  String toString() => message;
}

/// 可插拔本地密钥存储回调（默认走 `cloud_sync_e2ee_*` 本机私有 KV，自动被 WebDAV 与云同步过滤）
typedef E2eeKvReader = Future<String?> Function(String key);
typedef E2eeKvWriter = Future<void> Function(String key, String value);

/// 端到端加密（E2EE）同步密钥与开关服务：
/// - 开关 `cloud_sync_e2ee_enabled_<uid>` 默认 **OFF**；
/// - 开启时由用户自定义密码（≥8 位）经 PBKDF2-HMAC-SHA256 (210,000 次, 16B 随机盐) 派生 256 位密钥；
/// - 本机仅缓存派生后的密钥字节与 salt（绝不保存或上传明文密码），换机只需输入一次；
/// - 加解密采用 AES-256-GCM（每次随机 12B nonce），错密码立即抛 [E2eeDecryptException] 且绝不破坏本地数据。
class E2eeSyncKeyService {
  E2eeSyncKeyService._();
  static final E2eeSyncKeyService instance = E2eeSyncKeyService._();

  static const int minPassphraseLength = 8;
  static const int defaultIterations = 210000;
  static const int saltLength = 16;
  static const int nonceLength = 12;
  static const int keyLength = 32;
  static const String kdfAlg = 'PBKDF2-HMAC-SHA256';
  static const String cipherAlg = 'AES-256-GCM';

  static String enabledKey(String uid) => 'cloud_sync_e2ee_enabled_$uid';
  static String keySlotKey(String uid) => 'cloud_sync_e2ee_key_$uid';

  static final Random _secureRandom = Random.secure();

  static Uint8List _randomBytes(int length) =>
      Uint8List.fromList(List<int>.generate(length, (_) => _secureRandom.nextInt(256)));

  static String generateRandomPassphrase({int length = 16}) {
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#%';
    return List<String>.generate(length, (_) => alphabet[_secureRandom.nextInt(alphabet.length)]).join();
  }

  /// 从用户口令与随机盐派生 256 位 AES 密钥（纯函数，可跨端复现）
  static Uint8List deriveKey({
    required String passphrase,
    required Uint8List salt,
    int iterations = defaultIterations,
  }) {
    final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
      ..init(Pbkdf2Parameters(salt, iterations, keyLength));
    return derivator.process(Uint8List.fromList(utf8.encode(passphrase)));
  }

  /// 加密任意 JSON 对象为标准云端信封
  static Map<String, dynamic> encryptJson(
    Map<String, dynamic> plainJson, {
    required Uint8List key,
    required Uint8List salt,
    int iterations = defaultIterations,
    Uint8List? nonceOverride,
  }) {
    if (key.length != keyLength) {
      throw ArgumentError('E2EE key must be 32 bytes');
    }
    final nonce = nonceOverride ?? _randomBytes(nonceLength);
    final plainBytes = Uint8List.fromList(utf8.encode(jsonEncode(plainJson)));
    final cipher = GCMBlockCipher(AESEngine())
      ..init(true, AEADParameters(KeyParameter(key), 128, nonce, Uint8List(0)));
    final sealed = cipher.process(plainBytes);
    return <String, dynamic>{
      'schemaVersion': 1,
      'keyMode': 'passphrase',
      'kdf': <String, dynamic>{
        'alg': kdfAlg,
        'salt': base64Encode(salt),
        'iterations': iterations,
      },
      'cipher': cipherAlg,
      'nonce': base64Encode(nonce),
      'ciphertext': base64Encode(sealed),
    };
  }

  /// 判断载荷是否为标准 E2EE 信封
  static bool isEncryptedEnvelope(Map<String, dynamic>? payload) =>
      payload != null &&
      payload['ciphertext'] is String &&
      '${payload['ciphertext']}'.trim().isNotEmpty &&
      payload['nonce'] is String;

  /// 使用给定密钥解密信封（错密码/篡改立即抛 [E2eeDecryptException]）
  static Map<String, dynamic> decryptEnvelope(
    Map<String, dynamic> envelope, {
    required Uint8List key,
  }) {
    try {
      if (key.length != keyLength) {
        throw const E2eeDecryptException('本地同步密钥无效');
      }
      final nonce = base64Decode('${envelope['nonce'] ?? ''}');
      final sealed = base64Decode('${envelope['ciphertext'] ?? ''}');
      final cipher = GCMBlockCipher(AESEngine())
        ..init(false, AEADParameters(KeyParameter(key), 128, nonce, Uint8List(0)));
      final plainBytes = cipher.process(sealed);
      final decoded = jsonDecode(utf8.decode(plainBytes));
      if (decoded is! Map) {
        throw const E2eeDecryptException('解密内容不是合法 JSON 对象');
      }
      return Map<String, dynamic>.from(decoded);
    } on E2eeDecryptException {
      rethrow;
    } catch (_) {
      throw const E2eeDecryptException('同步密钥不正确或云端密文已损坏');
    }
  }

  /// 从信封 KDF 参数 + 用户口令派生密钥并执行解密校验
  static ({Uint8List key, Uint8List salt, int iterations, Map<String, dynamic> payload})
      unlockEnvelopeWithPassphrase(
    Map<String, dynamic> envelope, {
    required String passphrase,
  }) {
    final kdf = envelope['kdf'];
    if (kdf is! Map) {
      throw const E2eeDecryptException('云端密文缺少 KDF 参数');
    }
    final saltStr = '${kdf['salt'] ?? ''}'.trim();
    final iterations = (kdf['iterations'] as num?)?.toInt() ?? defaultIterations;
    if (saltStr.isEmpty || iterations <= 0) {
      throw const E2eeDecryptException('云端密文 KDF 参数无效');
    }
    final salt = base64Decode(saltStr);
    final key = deriveKey(passphrase: passphrase, salt: salt, iterations: iterations);
    final payload = decryptEnvelope(envelope, key: key);
    return (key: key, salt: salt, iterations: iterations, payload: payload);
  }

  Future<bool> isEnabled(String uid, {E2eeKvReader? kvReadOverride}) async {
    if (uid.trim().isEmpty) return false;
    final read = kvReadOverride ?? AppDatabase.instance.getVar;
    final raw = await read(enabledKey(uid.trim()));
    return raw == 'true';
  }

  Future<({Uint8List key, Uint8List salt, int iterations})?> loadLocalKey(
    String uid, {
    E2eeKvReader? kvReadOverride,
  }) async {
    if (uid.trim().isEmpty) return null;
    final read = kvReadOverride ?? AppDatabase.instance.getVar;
    final raw = await read(keySlotKey(uid.trim()));
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final key = base64Decode('${decoded['key'] ?? ''}');
      final salt = base64Decode('${decoded['salt'] ?? ''}');
      final iterations = (decoded['iterations'] as num?)?.toInt() ?? defaultIterations;
      if (key.length != keyLength || salt.isEmpty) return null;
      return (key: key, salt: salt, iterations: iterations);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveLocalKey(
    String uid, {
    required Uint8List key,
    required Uint8List salt,
    int iterations = defaultIterations,
    E2eeKvWriter? kvWriteOverride,
  }) async {
    final write = kvWriteOverride ?? AppDatabase.instance.putVar;
    final cleanUid = uid.trim();
    await write(
      keySlotKey(cleanUid),
      jsonEncode({
        'key': base64Encode(key),
        'salt': base64Encode(salt),
        'iterations': iterations,
      }),
    );
    await write(enabledKey(cleanUid), 'true');
  }

  /// 首次开启：校验密码强度、生成随机盐并缓存派生密钥（不存明文密码）
  Future<({Uint8List key, Uint8List salt, int iterations})> enableWithNewPassphrase(
    String uid, {
    required String passphrase,
    int iterations = defaultIterations,
    E2eeKvWriter? kvWriteOverride,
  }) async {
    if (passphrase.length < minPassphraseLength) {
      throw ArgumentError('同步密码长度至少 $minPassphraseLength 位');
    }
    final salt = _randomBytes(saltLength);
    final key = deriveKey(passphrase: passphrase, salt: salt, iterations: iterations);
    await saveLocalKey(uid, key: key, salt: salt, iterations: iterations, kvWriteOverride: kvWriteOverride);
    return (key: key, salt: salt, iterations: iterations);
  }

  /// 关闭开关并清除本机派生密钥缓存
  Future<void> disable(
    String uid, {
    bool forgetLocalKey = true,
    E2eeKvWriter? kvWriteOverride,
  }) async {
    final write = kvWriteOverride ?? AppDatabase.instance.putVar;
    final cleanUid = uid.trim();
    await write(enabledKey(cleanUid), 'false');
    if (forgetLocalKey) {
      await write(keySlotKey(cleanUid), '');
    }
  }
}
