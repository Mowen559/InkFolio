import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../../core/engine/bridge/engine_filesystem_bridge.dart';

/// 云深（rule-yunshen）沙箱搜源规则读写仓储（直接与 hiker://files/rules/LoyDgIk/aliSimpleRules.json 互通）
class YunshenSourceStore {
  YunshenSourceStore._();

  static const String virtualPath = 'hiker://files/rules/LoyDgIk/aliSimpleRules.json';

  @visibleForTesting
  static String? testRuleFilesDirOverride;

  static Future<List<Map<String, dynamic>>> loadRules() async {
    try {
      final file = EngineFileSystemBridge.resolveReadableHikerFile(
        virtualPath,
        ruleFilesDirectory: testRuleFilesDirOverride,
      );
      if (file == null || !await file.exists()) return const [];
      final raw = (await file.readAsString()).trim();
      if (raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .where((m) => '${m['name'] ?? ''}'.trim().isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _saveRules(List<Map<String, dynamic>> rules) async {
    final file = EngineFileSystemBridge.resolveHikerFile(
          virtualPath,
          ruleFilesDirectory: testRuleFilesDirOverride,
        ) ??
        File(
          EngineFileSystemBridge.resolveAbsolutePath(
            virtualPath,
            ruleFilesDirectory: testRuleFilesDirOverride,
          ),
        );
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(rules));
    EngineFileSystemBridge.invalidateDirCache();
  }

  static Future<void> toggleRule(String name, bool enabled) async {
    final list = (await loadRules()).map((m) => Map<String, dynamic>.from(m)).toList();
    final idx = list.indexWhere((e) => '${e['name'] ?? ''}'.trim() == name.trim());
    if (idx < 0) return;
    list[idx]['forbidden'] = !enabled;
    await _saveRules(list);
  }

  static Future<void> pinRule(String name) async {
    final list = (await loadRules()).map((m) => Map<String, dynamic>.from(m)).toList();
    final idx = list.indexWhere((e) => '${e['name'] ?? ''}'.trim() == name.trim());
    if (idx < 0) return;
    final picked = list.removeAt(idx);
    picked['forbidden'] = false;
    list.insert(0, picked);
    await _saveRules(list);
  }

  static Future<void> deleteRule(String name) async {
    final list = (await loadRules()).map((m) => Map<String, dynamic>.from(m)).toList();
    final before = list.length;
    list.removeWhere((e) => '${e['name'] ?? ''}'.trim() == name.trim());
    if (list.length != before) await _saveRules(list);
  }

  static Future<void> batchToggle(bool enableAll) async {
    final list = (await loadRules()).map((m) => Map<String, dynamic>.from(m)).toList();
    if (list.isEmpty) return;
    for (final item in list) {
      item['forbidden'] = !enableAll;
    }
    await _saveRules(list);
  }

  static Future<int> importRawJson(String rawJson) async {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) return 0;
    final parsed = jsonDecode(trimmed);
    final incoming = parsed is List
        ? parsed.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList()
        : (parsed is Map ? [Map<String, dynamic>.from(parsed)] : const <Map<String, dynamic>>[]);
    if (incoming.isEmpty) return 0;

    final current = (await loadRules()).map((m) => Map<String, dynamic>.from(m)).toList();
    var added = 0;
    for (final rule in incoming) {
      final name = '${rule['name'] ?? ''}'.trim();
      if (name.isEmpty) continue;
      final idx = current.indexWhere((x) => '${x['name'] ?? ''}'.trim() == name);
      if (idx >= 0) {
        current[idx] = {...current[idx], ...rule};
      } else {
        current.add(rule);
        added++;
      }
    }
    await _saveRules(current);
    return added;
  }
}
