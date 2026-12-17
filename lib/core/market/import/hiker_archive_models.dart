import '../../../domain/models/rule.dart';

/// 可识别的海阔视界文件 / 归档类型
enum HikerArchiveKind {
  /// 单小程序包（*.hk小程序.zip / *.hkzip，含 rule.json + libs.zip/data.zip）
  hkZipPackage,

  /// 小程序合集包（*.hk合集.zip / *.hkpkg，内含多个小程序包或规则文件）
  hkCollectionPackage,

  /// 海阔视界完整备份压缩包（hikerV*.zip，含 hiker_*.db + rules.zip/data.zip/shared_prefs.zip）
  hikerFullBackup,

  /// 海阔视界独立 SQLite 数据库（hiker_*.db / hiker.db）
  sqliteDatabase,

  /// 跨端 JSON 全量备份包（含 rules.json + user_data.json）
  jsonBackupBundle,

  /// 墨海云笈专属全量备份包（*.dcbackup，支持双端无损互导）
  deepcloudFullBackup,

  /// 单文件规则（*.hiker / *.json / *.txt / 口令文本）
  ruleTextFile,

  /// Python 扩展源脚本（*.py / 含 Python 爬虫资源的本地包，自动接入影客数据源）
  pythonSource,
}

extension HikerArchiveKindLabel on HikerArchiveKind {
  String get displayLabel {
    switch (this) {
      case HikerArchiveKind.hkZipPackage:
        return '离线小程序包';
      case HikerArchiveKind.hkCollectionPackage:
        return '扩展合集包';
      case HikerArchiveKind.hikerFullBackup:
        return '完整备份压缩包';
      case HikerArchiveKind.sqliteDatabase:
        return '备份数据库';
      case HikerArchiveKind.jsonBackupBundle:
        return 'JSON 全量备份包';
      case HikerArchiveKind.deepcloudFullBackup:
        return '墨海云笈全量备份包';
      case HikerArchiveKind.ruleTextFile:
        return '扩展规则文件';
      case HikerArchiveKind.pythonSource:
        return 'Python 扩展源';
    }
  }
}

/// 海阔小程序包与备份压缩包统一导入结果
class HikerArchiveImportResult {
  final bool success;
  final HikerArchiveKind? kind;
  final String message;
  final List<HikerRule> importedRules;
  final int historyCount;
  final int favoriteCount;
  final int assetFileCount;
  final int varCount;
  final List<String> warnings;

  const HikerArchiveImportResult({
    required this.success,
    this.kind,
    required this.message,
    this.importedRules = const [],
    this.historyCount = 0,
    this.favoriteCount = 0,
    this.assetFileCount = 0,
    this.varCount = 0,
    this.warnings = const [],
  });

  int get ruleCount => importedRules.length;

  /// 构建精炼可读的导入明细摘要
  String buildDetailSummary() {
    final parts = <String>[];
    if (ruleCount > 0) parts.add('小程序 $ruleCount 个');
    if (assetFileCount > 0) parts.add('依赖/数据文件 $assetFileCount 个');
    if (historyCount > 0) parts.add('历史记录 $historyCount 条');
    if (favoriteCount > 0) parts.add('收藏 $favoriteCount 条');
    if (varCount > 0) parts.add('偏好配置 $varCount 项');
    if (parts.isEmpty) return message;
    return parts.join(' · ');
  }
}

/// SQLite 备份库解析汇总
class HikerSqliteReadSummary {
  final List<HikerRule> importedRules;
  final int historyCount;
  final int favoriteCount;
  final int varCount;
  final List<String> warnings;

  const HikerSqliteReadSummary({
    this.importedRules = const [],
    this.historyCount = 0,
    this.favoriteCount = 0,
    this.varCount = 0,
    this.warnings = const [],
  });
}
