import 'package:flutter/foundation.dart';

/// 统一智能导入可识别的内容类型。
enum UnifiedImportKind {
  ruleCommand('小程序 / 规则', '导入至「我的程序」'),
  dslApp('DSL 应用', '导入至「我的程序」'),
  capabilityBase('能力底座', '自动注册至「能力底座」'),
  repoIndex('规则仓库', '订阅并同步仓库索引'),
  adblock('广告过滤规则', '写入浏览器过滤规则'),
  tvboxConfig('TVBox 配置', '加入「源管理」公共源池'),
  catvodConfig('CatVod 猫源', '加入「源管理」公共源池'),
  lxMusicSource('洛雪音源', '加入「源管理」公共源池'),
  danmakuApi('弹幕接口 / 规则', '加入「源管理」公共源池'),
  hlsAdRule('视频去广规则', '加入「源管理」公共源池'),
  pythonSource('Python 源', '同步至「源管理」扩展源'),
  livePlaylist('直播列表', '加入「源管理」直播源'),
  sourcePack('资源包 (ZIP)', '解压并导入包内源与脚本'),
  ruleArchive('小程序合集包', '导入包内小程序与资源'),
  skinPackage('主题皮肤 (.dcskin)', '预览并加入本地主题库'),
  backupArchive('备份恢复包', '可能覆盖或合并本地数据'),
  unknownJson('未知 JSON', '请确认目标导入类型'),
  sourceUrl('外部链接', '请确认链接用途类型');

  final String label;
  final String destinationHint;
  const UnifiedImportKind(this.label, this.destinationHint);

  bool get isDestructive => this == UnifiedImportKind.backupArchive;

  bool get supportsCustomTitle => switch (this) {
        UnifiedImportKind.backupArchive ||
        UnifiedImportKind.adblock ||
        UnifiedImportKind.repoIndex ||
        UnifiedImportKind.ruleArchive ||
        UnifiedImportKind.sourcePack =>
          false,
        _ => true,
      };

  bool get supportsCustomGroup => switch (this) {
        UnifiedImportKind.ruleCommand ||
        UnifiedImportKind.dslApp ||
        UnifiedImportKind.ruleArchive ||
        UnifiedImportKind.tvboxConfig ||
        UnifiedImportKind.catvodConfig ||
        UnifiedImportKind.lxMusicSource ||
        UnifiedImportKind.danmakuApi ||
        UnifiedImportKind.hlsAdRule ||
        UnifiedImportKind.pythonSource ||
        UnifiedImportKind.livePlaylist ||
        UnifiedImportKind.sourcePack =>
          true,
        _ => false,
      };
}

/// 识别置信度：high 直通；medium/low 展示「切换类型」修正入口。
enum ImportConfidence { high, medium, low }

/// 预检产物（纯只读分析结果，不写入任何数据库）。
@immutable
class UnifiedImportPlan {
  final UnifiedImportKind kind;
  final ImportConfidence confidence;
  final String title;
  final String summary;
  final bool isDestructive;
  final List<UnifiedImportKind> allowedOverrides;
  final String? rawText;
  final List<String> filePaths;

  const UnifiedImportPlan({
    required this.kind,
    required this.confidence,
    required this.title,
    required this.summary,
    this.isDestructive = false,
    this.allowedOverrides = const [],
    this.rawText,
    this.filePaths = const [],
  });

  bool get needsOverrideHint =>
      confidence != ImportConfidence.high && allowedOverrides.isNotEmpty;

  String get statusLabel =>
      confidence == ImportConfidence.high ? '已识别' : '猜测';
}

/// 统一执行结果。
@immutable
class UnifiedImportResult {
  final bool success;
  final String message;
  final UnifiedImportKind kind;
  final int count;

  const UnifiedImportResult({
    required this.success,
    required this.message,
    required this.kind,
    this.count = 0,
  });
}
