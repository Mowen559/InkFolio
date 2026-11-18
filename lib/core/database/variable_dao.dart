import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

/// 规则变量隔离持久化数据访问对象 (VariableDao)
/// 负责 storage0、规则独立命名空间变量 (ruleTitle@key) 与系统全局配置变量
class VariableDao {
  final Future<Database> Function() _getDb;
  final VoidCallback? onUserDataChanged;

  const VariableDao(this._getDb, {this.onUserDataChanged});

  /// 写入或更新变量 (key-value)
  Future<void> putVar(String key, String value) async {
    try {
      final db = await _getDb();
      await db.insert(
        'hk_storage',
        {
          'storage_key': key,
          'storage_value': value.toString(),
          'update_time': DateTime.now().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      onUserDataChanged?.call();
    } catch (e) {
      debugPrint('[VariableDao] putVar $key 失败: $e');
    }
  }

  /// 获取单个变量
  Future<String?> getVar(String key) async {
    final db = await _getDb();
    final maps = await db.query(
      'hk_storage',
      where: 'storage_key = ?',
      whereArgs: [key],
    );
    if (maps.isNotEmpty) {
      return maps.first['storage_value'] as String?;
    }
    return null;
  }

  /// 获取指定前缀的所有变量 (用于 JS 沙箱快速预热缓存)
  Future<Map<String, String>> getVarsByPrefix(String prefix) async {
    final db = await _getDb();
    final maps = await db.query(
      'hk_storage',
      where: 'storage_key LIKE ?',
      whereArgs: ['$prefix%'],
    );
    final result = <String, String>{};
    for (final map in maps) {
      final k = map['storage_key'] as String?;
      final v = map['storage_value'] as String?;
      if (k != null && v != null) {
        result[k] = v;
      }
    }
    return result;
  }

  /// 获取所有存储变量 (用于沙箱隔离命名空间多维度预热与跨作用域自愈)
  Future<Map<String, String>> getAllVars() async {
    final db = await _getDb();
    final maps = await db.query('hk_storage');
    final result = <String, String>{};
    for (final map in maps) {
      final k = map['storage_key'] as String?;
      final v = map['storage_value'] as String?;
      if (k != null && v != null) {
        result[k] = v;
      }
    }
    return result;
  }

  /// 清除单个变量
  Future<void> clearVar(String key) async {
    final db = await _getDb();
    await db.delete(
      'hk_storage',
      where: 'storage_key = ?',
      whereArgs: [key],
    );
  }

  /// 批量清理指定前缀的存储变量（用于短效凭据失效后的沙箱缓存自动清理与自愈）
  Future<void> clearVarsByPrefix(String prefix) async {
    final db = await _getDb();
    await db.delete(
      'hk_storage',
      where: 'storage_key LIKE ?',
      whereArgs: ['$prefix%'],
    );
  }
}
