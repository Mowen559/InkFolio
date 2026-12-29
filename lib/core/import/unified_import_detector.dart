import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import '../market/hiker_adblock_token_parser.dart';
import '../market/import/rule_command_classifier.dart';
import '../theme/dcskin_adapter.dart';
import '../toolkits/unified_source_domain.dart';
import '../toolkits/unified_source_ingestor.dart';
import 'unified_import_models.dart';

/// 统一智能导入纯只读识别器（零 JS 执行、零数据库写入）。
class UnifiedImportDetector {
  UnifiedImportDetector._();

  static const List<UnifiedImportKind> urlOverrides = [
    UnifiedImportKind.tvboxConfig,
    UnifiedImportKind.catvodConfig,
    UnifiedImportKind.lxMusicSource,
    UnifiedImportKind.danmakuApi,
    UnifiedImportKind.hlsAdRule,
    UnifiedImportKind.repoIndex,
    UnifiedImportKind.livePlaylist,
    UnifiedImportKind.ruleCommand,
  ];

  static const List<UnifiedImportKind> jsonOverrides = [
    UnifiedImportKind.ruleCommand,
    UnifiedImportKind.tvboxConfig,
    UnifiedImportKind.dslApp,
    UnifiedImportKind.skinPackage,
    UnifiedImportKind.hlsAdRule,
    UnifiedImportKind.danmakuApi,
  ];

  static const List<UnifiedImportKind> zipOverrides = [
    UnifiedImportKind.ruleArchive,
    UnifiedImportKind.sourcePack,
    UnifiedImportKind.backupArchive,
  ];

  /// 预检用户输入文本（口令、URL、JSON、广告规则）。
  static UnifiedImportPlan? inspectText(String rawInput) {
    final text = rawInput.trim();
    if (text.isEmpty) return null;

    if (HikerAdblockTokenParser.parse(text) != null) {
      return UnifiedImportPlan(
        kind: UnifiedImportKind.adblock,
        confidence: ImportConfidence.high,
        title: '广告过滤规则',
        summary: '将写入浏览器过滤规则',
        rawText: text,
      );
    }

    if (text.startsWith('dcapp1:') || text.startsWith('dcapp1j:')) {
      return UnifiedImportPlan(
        kind: UnifiedImportKind.dslApp,
        confidence: ImportConfidence.high,
        title: RuleCommandClassifier.extractRuleTitlePreview(text),
        summary: 'DSL 应用 · 导入至「我的程序」',
        rawText: text,
      );
    }

    final lower = text.toLowerCase();
    if ((lower.startsWith('http://') || lower.startsWith('https://')) &&
        !text.contains('\n')) {
      return _inspectUrl(text);
    }

    if (text.startsWith('{') || text.startsWith('[')) {
      final jsonPlan = _inspectJsonText(text, sourceLabel: '粘贴 JSON');
      if (jsonPlan != null) return jsonPlan;
    }

    if (RuleCommandClassifier.isRuleCommand(text)) {
      return UnifiedImportPlan(
        kind: UnifiedImportKind.ruleCommand,
        confidence: ImportConfidence.high,
        title: RuleCommandClassifier.extractRuleTitlePreview(text),
        summary: '${RuleCommandClassifier.getRuleKindBadge(text)} · 导入至「我的程序」',
        rawText: text,
      );
    }

    if (text.contains('#EXTM3U') || text.contains(',#genre#')) {
      return UnifiedImportPlan(
        kind: UnifiedImportKind.livePlaylist,
        confidence: ImportConfidence.high,
        title: '直播源列表',
        summary: '将解析频道并加入「源管理」',
        rawText: text,
      );
    }

    return UnifiedImportPlan(
      kind: UnifiedImportKind.ruleCommand,
      confidence: ImportConfidence.low,
      title: '未明确识别的文本',
      summary: '可切换类型后尝试导入',
      allowedOverrides: urlOverrides,
      rawText: text,
    );
  }

  /// 预检本地文件路径（只读取扩展名、ZIP 条目名或少量文本头，不修改任何数据）。
  static Future<UnifiedImportPlan> inspectFiles(List<String> paths) async {
    if (paths.isEmpty) {
      return const UnifiedImportPlan(
        kind: UnifiedImportKind.unknownJson,
        confidence: ImportConfidence.low,
        title: '未选择文件',
        summary: '请选择至少一个本地文件',
      );
    }
    if (paths.length > 1) {
      final allPy = paths.every((f) => f.toLowerCase().endsWith('.py'));
      final allLive = paths.every((f) {
        final l = f.toLowerCase();
        return l.endsWith('.m3u') || l.endsWith('.m3u8') || l.endsWith('.txt');
      });
      if (allPy) {
        return UnifiedImportPlan(
          kind: UnifiedImportKind.pythonSource,
          confidence: ImportConfidence.high,
          title: '${paths.length} 个 Python 源',
          summary: '批量导入至「源管理」扩展源',
          filePaths: paths,
        );
      }
      if (allLive) {
        return UnifiedImportPlan(
          kind: UnifiedImportKind.livePlaylist,
          confidence: ImportConfidence.high,
          title: '${paths.length} 个直播列表',
          summary: '批量解析并加入「源管理」',
          filePaths: paths,
        );
      }
      return UnifiedImportPlan(
        kind: UnifiedImportKind.sourcePack,
        confidence: ImportConfidence.medium,
        title: '已选 ${paths.length} 个文件',
        summary: '将按文件类型逐个自动导入',
        allowedOverrides: zipOverrides,
        filePaths: paths,
      );
    }

    final filePath = paths.first;
    final name = p.basename(filePath);
    final lower = name.toLowerCase();

    if (lower.endsWith('.dcskin')) {
      return UnifiedImportPlan(
        kind: UnifiedImportKind.skinPackage,
        confidence: ImportConfidence.high,
        title: name,
        summary: '预览并加入本地主题库',
        filePaths: paths,
      );
    }
    if (lower.endsWith('.dcbackup') || lower.endsWith('.db')) {
      return UnifiedImportPlan(
        kind: UnifiedImportKind.backupArchive,
        confidence: ImportConfidence.high,
        title: name,
        summary: '恢复备份可能覆盖或合并本地数据',
        isDestructive: true,
        filePaths: paths,
      );
    }
    if (lower.endsWith('.py')) {
      return UnifiedImportPlan(
        kind: UnifiedImportKind.pythonSource,
        confidence: ImportConfidence.high,
        title: name,
        summary: '将同步至「源管理」供影客调用',
        filePaths: paths,
      );
    }
    if (lower.endsWith('.m3u') || lower.endsWith('.m3u8')) {
      return UnifiedImportPlan(
        kind: UnifiedImportKind.livePlaylist,
        confidence: ImportConfidence.high,
        title: name,
        summary: '将解析直播频道并加入「源管理」',
        filePaths: paths,
      );
    }
    if (lower.endsWith('.hkzip') || lower.endsWith('.hkpkg') || lower.endsWith('.hiker')) {
      return UnifiedImportPlan(
        kind: UnifiedImportKind.ruleArchive,
        confidence: ImportConfidence.high,
        title: name,
        summary: '小程序包 · 导入至「我的程序」',
        filePaths: paths,
      );
    }
    if (lower.endsWith('.zip')) {
      return _inspectZip(filePath, name);
    }
    if (lower.endsWith('.js')) {
      try {
        final content = await File(filePath).readAsString();
        return _inspectJsText(content, sourceLabel: name, filePaths: paths);
      } catch (_) {}
    }
    if (lower.endsWith('.json') || lower.endsWith('.txt')) {
      try {
        final content = await File(filePath).readAsString();
        final byText = lower.endsWith('.json')
            ? _inspectJsonText(content, sourceLabel: name, filePaths: paths)
            : inspectText(content);
        if (byText != null) return byText;
      } catch (_) {}
    }

    return UnifiedImportPlan(
      kind: UnifiedImportKind.unknownJson,
      confidence: ImportConfidence.low,
      title: name,
      summary: '未识别文件格式，可手动切换类型',
      allowedOverrides: const [...jsonOverrides, UnifiedImportKind.backupArchive],
      filePaths: paths,
    );
  }

  static UnifiedImportPlan _inspectUrl(String url) {
    final lower = url.toLowerCase();
    final host = Uri.tryParse(url)?.host ?? url;
    if (lower.endsWith('.m3u') || lower.endsWith('.m3u8')) {
      return UnifiedImportPlan(
        kind: UnifiedImportKind.livePlaylist,
        confidence: ImportConfidence.high,
        title: host,
        summary: '直播订阅链接 · 加入「源管理」',
        rawText: url,
      );
    }
    if (lower.endsWith('.py')) {
      return UnifiedImportPlan(
        kind: UnifiedImportKind.pythonSource,
        confidence: ImportConfidence.high,
        title: host,
        summary: 'Python 源脚本链接',
        rawText: url,
      );
    }
    if (lower.contains('danmu') || lower.contains('dandan') || lower.contains('/api/v2')) {
      return UnifiedImportPlan(
        kind: UnifiedImportKind.danmakuApi,
        confidence: ImportConfidence.medium,
        title: host,
        summary: '猜测为弹幕接口 · 可切换类型',
        allowedOverrides: urlOverrides,
        rawText: url,
      );
    }
    if (lower.contains('lx') && lower.endsWith('.js')) {
      return UnifiedImportPlan(
        kind: UnifiedImportKind.lxMusicSource,
        confidence: ImportConfidence.medium,
        title: host,
        summary: '猜测为洛雪音源 · 可切换类型',
        allowedOverrides: urlOverrides,
        rawText: url,
      );
    }
    return UnifiedImportPlan(
      kind: UnifiedImportKind.sourceUrl,
      confidence: ImportConfidence.low,
      title: host,
      summary: '请选择此链接的类型',
      allowedOverrides: urlOverrides,
      rawText: url,
    );
  }

  static UnifiedImportPlan _inspectJsText(
    String raw, {
    required String sourceLabel,
    required List<String> filePaths,
  }) {
    final meta = AudioScriptMetadata.parse(raw);
    if (meta.looksLikeAudioScript) {
      final title = meta.name.isNotEmpty ? meta.name : sourceLabel;
      final summary = meta.isMusicFreePlugin
          ? 'MusicFree 音乐插件 · 加入「源管理」'
          : (meta.platforms.isNotEmpty
              ? '洛雪 / 自定义音源（${meta.platforms.join(',')}）· 加入「源管理」'
              : '洛雪 / 自定义音源 · 加入「源管理」');
      return UnifiedImportPlan(
        kind: UnifiedImportKind.lxMusicSource,
        confidence: ImportConfidence.high,
        title: title,
        summary: summary,
        filePaths: filePaths,
      );
    }
    if (UnifiedSourceIngestor.looksLikeDrpyOrFongMiJs(raw)) {
      return UnifiedImportPlan(
        kind: UnifiedImportKind.tvboxConfig,
        confidence: ImportConfidence.high,
        title: sourceLabel,
        summary: 'JS 影视源 · 加入「源管理」',
        filePaths: filePaths,
      );
    }
    if (raw.contains('catServerFactory') && raw.contains('start')) {
      return UnifiedImportPlan(
        kind: UnifiedImportKind.catvodConfig,
        confidence: ImportConfidence.medium,
        title: sourceLabel,
        summary: 'CatVod 猫源脚本 · 建议导入完整目录或 .zip',
        allowedOverrides: const [
          UnifiedImportKind.catvodConfig,
          UnifiedImportKind.lxMusicSource,
          UnifiedImportKind.tvboxConfig,
          UnifiedImportKind.sourcePack,
        ],
        filePaths: filePaths,
      );
    }
    return UnifiedImportPlan(
      kind: UnifiedImportKind.lxMusicSource,
      confidence: ImportConfidence.low,
      title: sourceLabel,
      summary: '猜测为 JS 音源脚本，请确认或切换类型',
      allowedOverrides: const [
        UnifiedImportKind.lxMusicSource,
        UnifiedImportKind.tvboxConfig,
        UnifiedImportKind.catvodConfig,
        UnifiedImportKind.sourcePack,
      ],
      filePaths: filePaths,
    );
  }

  static UnifiedImportPlan? _inspectJsonText(
    String raw, {
    required String sourceLabel,
    List<String> filePaths = const [],
  }) {
    final skin = DcSkinAdapter.importFromJson(raw);
    if (skin != null && (raw.contains('schemaVersion') || raw.contains('"palettes"'))) {
      return UnifiedImportPlan(
        kind: UnifiedImportKind.skinPackage,
        confidence: ImportConfidence.high,
        title: skin.name,
        summary: '主题皮肤 · 预览后加入主题库',
        rawText: raw,
        filePaths: filePaths,
      );
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        if (decoded['kind'] == 'DeepApp') {
          final appMap = decoded['app'] is Map ? decoded['app'] as Map : const {};
          final isCap = decoded['capabilityBase'] == true ||
              appMap['capabilityBase'] == true ||
              appMap['hiddenInLauncher'] == true ||
              '${appMap['kind'] ?? ''}'.trim().toLowerCase() == 'capability';
          if (isCap) {
            return UnifiedImportPlan(
              kind: UnifiedImportKind.capabilityBase,
              confidence: ImportConfidence.high,
              title: '${appMap['name'] ?? sourceLabel}',
              summary: '能力底座 · 自动注册至「能力底座」并隐身于「我的程序」',
              rawText: raw,
              filePaths: filePaths,
            );
          }
          return UnifiedImportPlan(
            kind: UnifiedImportKind.dslApp,
            confidence: ImportConfidence.high,
            title: '${appMap['name'] ?? sourceLabel}',
            summary: 'DSL 应用 · 导入至「我的程序」',
            rawText: raw,
            filePaths: filePaths,
          );
        }
        if (decoded.containsKey('sites') ||
            decoded.containsKey('spider') ||
            decoded.containsKey('lives')) {
          final siteCount = (decoded['sites'] is List) ? (decoded['sites'] as List).length : 0;
          return UnifiedImportPlan(
            kind: UnifiedImportKind.tvboxConfig,
            confidence: ImportConfidence.high,
            title: sourceLabel,
            summary: siteCount > 0 ? 'TVBox 配置（$siteCount 个站点）' : 'TVBox 配置 · 加入「源管理」',
            rawText: raw,
            filePaths: filePaths,
          );
        }
        if (decoded.containsKey('find_rule') ||
            decoded.containsKey('class_name') ||
            (decoded.containsKey('title') && decoded.containsKey('url'))) {
          return UnifiedImportPlan(
            kind: UnifiedImportKind.ruleCommand,
            confidence: ImportConfidence.high,
            title: '${decoded['title'] ?? sourceLabel}',
            summary: '小程序规则 · 导入至「我的程序」',
            rawText: raw,
            filePaths: filePaths,
          );
        }
      }
    } catch (_) {
      return null;
    }
    return UnifiedImportPlan(
      kind: UnifiedImportKind.unknownJson,
      confidence: ImportConfidence.low,
      title: sourceLabel,
      summary: '未能确定 JSON 用途，请切换类型',
      allowedOverrides: jsonOverrides,
      rawText: raw,
      filePaths: filePaths,
    );
  }

  static Future<UnifiedImportPlan> _inspectZip(String filePath, String name) async {
    try {
      final bytes = await File(filePath).readAsBytes();
      final archive = ZipDecoder().decodeBytes(bytes, verify: false);
      final names = archive.files.map((f) => f.name.toLowerCase()).toList();
      final hasBackup = names.any((n) =>
          n.contains('backup_manifest') ||
          n.contains('hk_storage') ||
          n.endsWith('user_data.json'));
      if (hasBackup) {
        return UnifiedImportPlan(
          kind: UnifiedImportKind.backupArchive,
          confidence: ImportConfidence.high,
          title: name,
          summary: '检测到备份清单，恢复可能覆盖本地数据',
          isDestructive: true,
          allowedOverrides: zipOverrides,
          filePaths: [filePath],
        );
      }
      final hasPyOrTvbox = names.any((n) =>
          n.endsWith('.py') || n.endsWith('.jar') || n.endsWith('config.json'));
      if (hasPyOrTvbox) {
        return UnifiedImportPlan(
          kind: UnifiedImportKind.sourcePack,
          confidence: ImportConfidence.medium,
          title: name,
          summary: '检测到脚本/配置，猜测为资源包源',
          allowedOverrides: zipOverrides,
          filePaths: [filePath],
        );
      }
    } catch (_) {}
    return UnifiedImportPlan(
      kind: UnifiedImportKind.ruleArchive,
      confidence: ImportConfidence.medium,
      title: name,
      summary: '猜测为小程序合集包 · 可切换类型',
      allowedOverrides: zipOverrides,
      filePaths: [filePath],
    );
  }
}
