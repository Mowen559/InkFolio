import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import 'dcskin_adapter.dart';

/// 本地已导入 `.dcskin` 2.0 主题皮肤库（仅本地持久化，严禁云端同步）。
class LocalSkinLibraryService extends ChangeNotifier {
  LocalSkinLibraryService._();
  static final LocalSkinLibraryService instance = LocalSkinLibraryService._();

  static const String storageKey = 'sys_installed_skins_v1';

  final List<({String id, String rawJson, DcSkinPackage pkg})> _entries = [];
  bool _initialized = false;

  @visibleForTesting
  Future<String?> Function(String key)? debugVarReaderOverride;

  @visibleForTesting
  Future<void> Function(String key, String value)? debugVarWriterOverride;

  List<({String id, String rawJson, DcSkinPackage pkg})> get entries =>
      List.unmodifiable(_entries);

  Future<void> init({bool force = false}) async {
    if (_initialized && !force) return;
    _initialized = true;
    _entries.clear();
    try {
      final raw = await _readVar(storageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map && item['rawJson'] is String) {
              final rawJson = item['rawJson'] as String;
              final pkg = DcSkinAdapter.importFromJson(rawJson);
              if (pkg != null) {
                final id = '${item['id'] ?? pkg.stableId}'.trim();
                _entries.add((id: id, rawJson: rawJson, pkg: pkg));
              }
            }
          }
        }
      }
      notifyListeners();
    } catch (e) {
      debugPrint('LocalSkinLibraryService.init error: $e');
    }
  }

  /// 保存或覆盖一条合法的 `.dcskin` 2.0 载荷并返回解析后的记录。
  Future<DcSkinPackage?> upsertFromJson(String rawJson) async {
    final pkg = DcSkinAdapter.importFromJson(rawJson);
    if (pkg == null) return null;
    final id = pkg.stableId;
    final idx = _entries.indexWhere((e) => e.id == id);
    final record = (id: id, rawJson: rawJson, pkg: pkg);
    if (idx >= 0) {
      _entries[idx] = record;
    } else {
      _entries.insert(0, record);
    }
    await _persistAndNotify();
    return pkg;
  }

  Future<void> removeById(String id) async {
    final before = _entries.length;
    _entries.removeWhere((e) => e.id == id);
    if (_entries.length != before) {
      await _persistAndNotify();
    }
  }

  String? rawJsonById(String id) {
    for (final e in _entries) {
      if (e.id == id) return e.rawJson;
    }
    return null;
  }

  Future<void> clear() async {
    _entries.clear();
    await _persistAndNotify();
  }

  Future<void> _persistAndNotify() async {
    notifyListeners();
    try {
      final payload = _entries
          .map((e) => {'id': e.id, 'name': e.pkg.name, 'rawJson': e.rawJson})
          .toList(growable: false);
      await _writeVar(storageKey, jsonEncode(payload));
    } catch (e) {
      debugPrint('LocalSkinLibraryService persist error: $e');
    }
  }

  Future<String?> _readVar(String key) =>
      debugVarReaderOverride != null
          ? debugVarReaderOverride!(key)
          : AppDatabase.instance.getVar(key);

  Future<void> _writeVar(String key, String value) =>
      debugVarWriterOverride != null
          ? debugVarWriterOverride!(key, value)
          : AppDatabase.instance.putVar(key, value);
}
