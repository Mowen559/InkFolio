import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../domain/models/rule.dart';

/// 秘密空间（Encrypted Secret Space）服务
/// 负责客户端私密规则/收藏的加盐密钥校验、锁定状态控制与列表隔离过滤。
class SecretSpaceService extends ChangeNotifier {
  SecretSpaceService._();
  static final SecretSpaceService instance = SecretSpaceService._();

  String _salt = '';
  String _verifierHash = '';
  bool _isLocked = true;
  Set<String> _secretRuleKeys = <String>{};
  bool _initialized = false;
  String? _storageDirOverride;

  bool get hasPasscode => _verifierHash.isNotEmpty;
  bool get isLocked => hasPasscode && _isLocked;
  Set<String> get secretRuleKeys => Set.unmodifiable(_secretRuleKeys);

  Future<File> _stateFile() async {
    final String baseDir;
    if (_storageDirOverride != null && _storageDirOverride!.isNotEmpty) {
      baseDir = _storageDirOverride!;
    } else {
      baseDir = (await getApplicationDocumentsDirectory()).path;
    }
    return File(p.join(baseDir, 'secret_space_state.json'));
  }

  Future<void> init({String? storageDirOverride}) async {
    if (storageDirOverride != null) {
      _storageDirOverride = storageDirOverride;
      _initialized = false;
    }
    if (_initialized) return;
    try {
      final file = await _stateFile();
      if (await file.exists()) {
        final data = jsonDecode(await file.readAsString());
        if (data is Map<String, dynamic>) {
          _salt = data['salt']?.toString() ?? '';
          _verifierHash = data['verifierHash']?.toString() ?? '';
          final rawKeys = data['secretRuleKeys'];
          _secretRuleKeys = rawKeys is List
              ? rawKeys.map((e) => e.toString()).toSet()
              : <String>{};
        }
      }
    } catch (_) {}
    _isLocked = _verifierHash.isNotEmpty;
    _initialized = true;
    notifyListeners();
  }

  Future<void> _persist() async {
    try {
      final file = await _stateFile();
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode({
        'salt': _salt,
        'verifierHash': _verifierHash,
        'secretRuleKeys': _secretRuleKeys.toList(),
      }));
    } catch (_) {}
  }

  String _generateSalt() {
    final rand = Random.secure();
    final bytes = List<int>.generate(16, (_) => rand.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  String _hashPasscode(String salt, String passcode) {
    return sha256.convert(utf8.encode('$salt::$passcode')).toString();
  }

  Future<bool> setupPasscode(String passcode) async {
    await init();
    final trimmed = passcode.trim();
    if (trimmed.length < 4) return false;
    _salt = _generateSalt();
    _verifierHash = _hashPasscode(_salt, trimmed);
    _isLocked = false;
    await _persist();
    notifyListeners();
    return true;
  }

  Future<bool> unlock(String passcode) async {
    await init();
    if (_verifierHash.isEmpty) {
      _isLocked = false;
      notifyListeners();
      return true;
    }
    if (_hashPasscode(_salt, passcode.trim()) == _verifierHash) {
      _isLocked = false;
      notifyListeners();
      return true;
    }
    return false;
  }

  void lock() {
    if (!hasPasscode) return;
    _isLocked = true;
    notifyListeners();
  }

  Future<void> markRuleSecret(String ruleKey, bool isSecret) async {
    await init();
    final key = ruleKey.trim();
    if (key.isEmpty) return;
    if (isSecret) {
      _secretRuleKeys.add(key);
    } else {
      _secretRuleKeys.remove(key);
    }
    await _persist();
    notifyListeners();
  }

  bool isRuleSecret(HikerRule rule) {
    if ((rule.group ?? '').trim() == '秘密空间') return true;
    return _secretRuleKeys.contains(rule.title.trim()) ||
        _secretRuleKeys.contains(rule.id.toString());
  }

  List<HikerRule> filterVisibleRules(List<HikerRule> rules) {
    if (!isLocked) return rules;
    return rules.where((r) => !isRuleSecret(r)).toList();
  }

  Future<void> clearSecretSpace({String? storageDirOverride}) async {
    if (storageDirOverride != null) _storageDirOverride = storageDirOverride;
    _salt = '';
    _verifierHash = '';
    _isLocked = true;
    _secretRuleKeys = <String>{};
    _initialized = true;
    try {
      final file = await _stateFile();
      if (await file.exists()) await file.delete();
    } catch (_) {}
    notifyListeners();
  }
}
