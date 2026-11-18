import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../network/http_client.dart';
import 'rule_cloud_paste_resolver.dart';
import 'rule_command_splitter.dart';
import 'rule_subcommand_importer.dart';

export 'rule_cloud_paste_resolver.dart';
export 'rule_command_splitter.dart';
export 'rule_subcommand_importer.dart';

/// 规则导入处理结果
class RuleImportResult {
  final bool success;
  final List<HikerRule> rules;
  final String message;
  final int subcommandCount;
  final List<String> warnings;

  RuleImportResult({
    required this.success,
    this.rules = const [],
    required this.message,
    this.subcommandCount = 0,
    this.warnings = const [],
  });
}

/// 全局规则更新响应式总线派生类
class RuleChangeNotifier extends ChangeNotifier {
  void notifyRuleChanged() => notifyListeners();
}

/// 递归解包收集箱（用于两阶段拓扑导入：先主程序与依赖文件，后子页面与扩展接口）
class _ResolvedImportBundle {
  final List<HikerRule> rules = [];
  final List<({Map<String, dynamic> pageJson, String? motherHint})> pageRules = [];
  final List<({String tag, String payload})> fileCommands = [];
  final List<String> interfaceCommands = [];
  final List<String> errors = [];
}

/// 规则口令与云剪贴板全能解析导入引擎 (RuleImportService)
///
/// 具备：
/// 1. 完整多口令批量拆包（支持多条云口令、多条 ￥home_rule_v2￥、并排 JSON 与混合合集，单条容错不中断）；
/// 2. 两阶段拓扑入库（先主程序与 js_url/file_url 依赖，再注入 page_rule 子页面与 @import= 子接口）；
/// 3. 云剪贴板嵌套子口令穿透识别、HTML 实体反转义与确定性防撞车 ID 落库。
class RuleImportService {
  static final RuleImportService instance = RuleImportService._init();
  RuleImportService._init();

  /// 全局规则更新响应式总线（通知主页、搜索页、弹窗联动刷新）
  static final RuleChangeNotifier changeNotifier = RuleChangeNotifier();

  /// 智能嗅探文本是否为可解析的规则口令或云剪切板短口令
  bool isRuleCommand(String rawInput) {
    final text = rawInput.trim();
    if (text.isEmpty || text.length < 5) return false;

    if (RuleCloudPasteResolver.anyCloudShortReg.hasMatch(text) ||
        RegExp(r'云[0-9]+[o0]+le\/', caseSensitive: false).hasMatch(text)) {
      return true;
    }

    if (RegExp(r'￥[a-zA-Z0-9_]+￥').hasMatch(text) ||
        text.contains('海阔视界规则分享') ||
        (text.contains('海阔视界') && text.contains('小程序【')) ||
        text.contains('base64://@') ||
        text.startsWith('rule://') ||
        text.contains('@import=')) {
      return true;
    }

    if ((text.startsWith('{') && text.endsWith('}')) || (text.startsWith('[') && text.endsWith(']'))) {
      if (text.contains('"title"') ||
          text.contains('"find_rule"') ||
          text.contains('"search_find"') ||
          text.contains('"searchFind"') ||
          (text.contains('"path"') && text.contains('"rule"'))) {
        return true;
      }
    }

    if ((text.startsWith('http://') || text.startsWith('https://')) &&
        (text.endsWith('.json') ||
            text.contains('/rule') ||
            text.contains('raw.githubusercontent.com') ||
            text.contains('jsdelivr.net'))) {
      return true;
    }

    return false;
  }

  /// 从口令中提取小程序名称（用于弹窗提示用户）
  String extractRuleTitlePreview(String rawInput) {
    final text = rawInput.trim();
    if (text.isEmpty) return '海阔小程序';

    final mSub = RegExp(r'小程序[：:]\s*([^\r\n]+)').firstMatch(text);
    if (mSub != null && mSub.group(1)!.trim().isNotEmpty) return mSub.group(1)!.trim();

    final mBracket = RegExp(r'小程序【([^】]+)】').firstMatch(text);
    if (mBracket != null && mBracket.group(1)!.trim().isNotEmpty) return mBracket.group(1)!.trim();

    final mB64 = RegExp(r'base64:\/\/@([^@]+)@').firstMatch(text);
    if (mB64 != null && mB64.group(1)!.trim().isNotEmpty) return mB64.group(1)!.trim();

    final mJsonTitle = RegExp(r'"title"\s*:\s*"([^"]+)"').firstMatch(text);
    if (mJsonTitle != null && mJsonTitle.group(1)!.trim().isNotEmpty) return mJsonTitle.group(1)!.trim();

    if (text.contains('云6oooole')) return '云剪切板 6 小程序';
    if (text.contains('云5oooole')) return '云剪切板 5 小程序';
    if (text.contains('云2oooole')) return '云剪切板 2 小程序';
    return '海阔小程序规则';
  }

  /// 获取口令分类徽章文案
  String getRuleKindBadge(String rawInput) {
    final text = rawInput.trim();
    if (text.contains('云6oooole') || text.contains('pasteme')) return '云剪切板 6';
    if (text.contains('云5oooole') || text.contains('cmd.im')) return '云剪切板 5';
    if (text.contains('云2oooole') || text.contains('netcut') || text.contains('textdb')) return '云剪切板 2';
    if (RegExp(r'云[0-9]+[o0]+le').hasMatch(text)) return '云口令';
    if (text.contains('￥page_rule￥')) return '子页面口令';
    if (text.contains('￥js_url￥') || text.contains('￥file_url￥')) return '依赖脚本口令';
    if (text.contains('￥home_rule_v2￥')) return '标准小程序 V2';
    if (text.contains('￥home_rule￥')) return '标准小程序';
    if (text.contains('base64://')) return 'Base64 离线口令';
    if (text.contains('@import=')) return '扩展接口口令';
    if (text.startsWith('http://') || text.startsWith('https://')) return '网络直链';
    if (text.startsWith('{') || text.startsWith('[')) return 'JSON 规则';
    return '海阔口令';
  }

  /// 核心入口：两阶段拓扑解析并入库（主程序与依赖先行，子页面与 @import= 子接口随后精准注入）
  Future<RuleImportResult> parseAndImport(
    String rawInput, {
    String? ruleFilesDirectory,
  }) async {
    final text = rawInput.trim();
    if (text.isEmpty) {
      return RuleImportResult(success: false, message: '输入内容为空');
    }

    try {
      final bundle = _ResolvedImportBundle();
      await _collectResolvedBundle(text, bundle, depth: 0);

      // Phase 1A: 落盘全部依赖脚本/文件子口令 (js_url / file_url)
      int subSuccessCount = 0;
      final subMessages = <String>[];
      for (final fileCmd in bundle.fileCommands) {
        final outcome = await RuleSubcommandImporter.importFileOrJsSubcommand(
          tag: fileCmd.tag,
          payload: fileCmd.payload,
          ruleFilesDirectory: ruleFilesDirectory,
        );
        if (outcome.success) {
          subSuccessCount++;
          subMessages.add(outcome.message);
        } else {
          bundle.errors.add(outcome.message);
        }
      }

      // Phase 1B: 按稳定 ID/标题去重后落库全部主程序规则
      final deduplicatedRules = _deduplicateRules(bundle.rules);
      for (final rule in deduplicatedRules) {
        await AppDatabase.instance.insertOrUpdateRule(rule);
      }

      // 若本批次恰好导入 1 个主程序，可作为同批省略母体名子口令的默认目标母体
      final HikerRule? singleBatchMother = deduplicatedRules.length == 1 ? deduplicatedRules.first : null;
      final affectedMothers = <String, HikerRule>{
        for (final r in deduplicatedRules) r.id: r,
      };

      // Phase 2A: 将子页面口令 (page_rule / 独立子页面 JSON) 合并进母体小程序的 pages 字段
      for (final pageEntry in bundle.pageRules) {
        final outcome = await RuleSubcommandImporter.importPageRuleToMother(
          pageJson: pageEntry.pageJson,
          motherHint: pageEntry.motherHint,
          preferredMother: singleBatchMother,
        );
        if (outcome.success) {
          subSuccessCount++;
          subMessages.add(outcome.message);
          if (outcome.affectedMother != null) {
            affectedMothers[outcome.affectedMother!.id] = outcome.affectedMother!;
          }
        } else {
          bundle.errors.add(outcome.message);
        }
      }

      // Phase 2B: 执行所有 @import= 子接口扩展口令注入主程序
      for (final ifaceCmd in bundle.interfaceCommands) {
        final outcome = await RuleSubcommandImporter.importRuleInterfaceCommand(
          ifaceCmd,
          preferredMother: singleBatchMother,
          ruleFilesDirectory: ruleFilesDirectory,
        );
        if (outcome.success) {
          subSuccessCount++;
          subMessages.add(outcome.message);
          if (outcome.affectedMother != null) {
            affectedMothers[outcome.affectedMother!.id] = outcome.affectedMother!;
          }
        } else {
          bundle.errors.add(outcome.message);
        }
      }

      final finalRules = affectedMothers.values.toList();
      if (deduplicatedRules.isEmpty && subSuccessCount == 0) {
        final errDetail = bundle.errors.isNotEmpty ? bundle.errors.first : '未能识别出有效的小程序规则或子口令';
        return RuleImportResult(success: false, message: errDetail, warnings: bundle.errors);
      }

      if (deduplicatedRules.isNotEmpty) {
        await AppDatabase.instance.setActiveRuleId(deduplicatedRules.first.id);
      }
      changeNotifier.notifyRuleChanged();

      final summary = _buildImportSummary(
        mainRules: deduplicatedRules,
        subSuccessCount: subSuccessCount,
        subMessages: subMessages,
        errors: bundle.errors,
      );

      return RuleImportResult(
        success: true,
        rules: finalRules,
        message: summary,
        subcommandCount: subSuccessCount,
        warnings: bundle.errors,
      );
    } catch (e) {
      debugPrint('[RuleImportService] 解析导入异常: $e');
      return RuleImportResult(success: false, message: '规则导入失败: $e');
    }
  }

  /// 兼容旧契约：递归多层解包并提纯出全部主程序 HikerRule 列表（已支持多条批量完整提取）
  Future<List<HikerRule>> resolveRulesFromText(String input, {int depth = 0}) async {
    final bundle = _ResolvedImportBundle();
    await _collectResolvedBundle(input, bundle, depth: depth);
    final rules = _deduplicateRules(bundle.rules);
    if (rules.isEmpty && bundle.errors.isNotEmpty) {
      throw Exception(bundle.errors.first);
    }
    return rules;
  }

  /// 递归多单元解包核心管线（单单元容错，不因某条过期口令中断整批）
  Future<void> _collectResolvedBundle(
    String input,
    _ResolvedImportBundle bundle, {
    required int depth,
    String? motherHint,
  }) async {
    if (depth > 6) {
      bundle.errors.add('口令递归解包层级超过限制');
      return;
    }

    final units = RuleCommandSplitter.splitCommandUnits(input);
    for (final unit in units) {
      try {
        await _resolveSingleUnit(unit, bundle, depth: depth, motherHint: motherHint);
      } catch (e) {
        debugPrint('[RuleImportService] 单条口令解包失败跳过: $e');
        bundle.errors.add(e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  Future<void> _resolveSingleUnit(
    String rawUnit,
    _ResolvedImportBundle bundle, {
    required int depth,
    String? motherHint,
  }) async {
    var current = rawUnit.trim();
    if (current.startsWith('\uFEFF')) current = current.substring(1).trim();
    if (current.isEmpty) return;

    // 0. 子接口扩展口令 (@import= 钩子，含从云剪贴板解包出来的嵌套 @import=)
    if (current.contains('@import=')) {
      bundle.interfaceCommands.add(current);
      return;
    }

    // 1. 直接 JSON 解析（自动区分主规则、独立子页面与嵌套口令数组）
    final directJson = RuleCommandSplitter.tryParseJsonPayload(current);
    if (directJson != null) {
      await _mergeJsonBatch(directJson, bundle, depth: depth, motherHint: motherHint);
      return;
    }

    // 2. ￥tag￥ 标准分享口令（支持 home_rule_v2 / home_rule_url / page_rule / sub_page / js_url / file_url）
    final tokenMatch = RegExp(r'￥([a-zA-Z0-9_]+)￥([\s\S]+)').firstMatch(current);
    if (tokenMatch != null) {
      final prefixHint = _extractMotherHint(current.substring(0, tokenMatch.start)) ?? motherHint;
      final tag = tokenMatch.group(1)!.toLowerCase();
      final payload = tokenMatch.group(2)!.trim();

      if (tag == 'js_url' || tag == 'file_url') {
        bundle.fileCommands.add((tag: tag, payload: payload));
        return;
      }
      if (tag == 'page_rule' || tag == 'sub_page') {
        await _resolvePageRulePayload(payload, bundle, motherHint: prefixHint);
        return;
      }
      if (tag == 'home_rule_url') {
        final resp = await AppHttpClient.instance.fetchText(payload, timeoutMs: 15000);
        if (resp.isEmpty) throw Exception('未能从规则直链下载到有效内容: $payload');
        await _collectResolvedBundle(resp, bundle, depth: depth + 1, motherHint: prefixHint);
        return;
      }
      await _collectResolvedBundle(payload, bundle, depth: depth + 1, motherHint: prefixHint);
      return;
    }

    // 3. 云剪贴板短口令 (PasteMe 云6 / cmd.im 云5 / NetCut&TextDB 云2)
    if (RuleCloudPasteResolver.anyCloudShortReg.hasMatch(current)) {
      final cloudContent = await RuleCloudPasteResolver.fetchCloudPasteContent(current);
      if (cloudContent != null && cloudContent.isNotEmpty) {
        final hint = _extractMotherHint(current) ?? motherHint;
        await _collectResolvedBundle(cloudContent, bundle, depth: depth + 1, motherHint: hint);
        return;
      }
    }

    // 4. Base64 编码规则：base64://@标题@... 或 rule://...
    final b64Match = RegExp(
      r'(?:base64:\/\/|rule:\/\/)(?:@([^@\r\n]+)@)?([a-zA-Z0-9+/=_\-\r\n\s]+)',
      caseSensitive: false,
    ).firstMatch(current);
    if (b64Match != null) {
      final headerHint = b64Match.group(1)?.trim();
      final decodedText = RuleCloudPasteResolver.safeDecodeBase64(b64Match.group(2)!);
      if (decodedText != null && decodedText.isNotEmpty) {
        await _collectResolvedBundle(
          decodedText,
          bundle,
          depth: depth + 1,
          motherHint: (headerHint != null && headerHint.isNotEmpty) ? headerHint : motherHint,
        );
        return;
      }
    }

    // 5. 纯 HTTP / HTTPS 规则直链
    if (current.startsWith('http://') || current.startsWith('https://')) {
      final urlMatch = RegExp(r'''(https?:\/\/[^\s"'<>]+)''').firstMatch(current);
      if (urlMatch != null) {
        final resp = await AppHttpClient.instance.fetchText(urlMatch.group(1)!, timeoutMs: 15000);
        if (resp.isNotEmpty) {
          await _collectResolvedBundle(resp, bundle, depth: depth + 1, motherHint: motherHint);
          return;
        }
      }
    }

    // 6. 文本内嵌平衡 JSON 块提取（避免贪婪正则吞并多对象）
    final blocks = RuleCommandSplitter.extractBalancedJsonBlocks(current);
    bool extractedAny = false;
    for (final block in blocks) {
      final parsed = RuleCommandSplitter.tryParseJsonPayload(block);
      if (parsed != null) {
        await _mergeJsonBatch(parsed, bundle, depth: depth, motherHint: motherHint);
        extractedAny = true;
      }
    }
    if (extractedAny) return;

    // 7. 无前缀纯 Base64 文本探测
    if (current.length > 30 && RegExp(r'^[a-zA-Z0-9+/=_\-\r\n\s]+$').hasMatch(current)) {
      final decoded = RuleCloudPasteResolver.safeDecodeBase64(current);
      if (decoded != null && decoded.isNotEmpty) {
        final parsed = RuleCommandSplitter.tryParseJsonPayload(decoded);
        if (parsed != null) {
          await _mergeJsonBatch(parsed, bundle, depth: depth, motherHint: motherHint);
          return;
        }
      }
    }

    throw Exception('未能识别该口令或规则格式');
  }

  Future<void> _mergeJsonBatch(
    ParsedJsonBatch batch,
    _ResolvedImportBundle bundle, {
    required int depth,
    String? motherHint,
  }) async {
    bundle.rules.addAll(batch.rules);
    for (final p in batch.pageRules) {
      bundle.pageRules.add((pageJson: p, motherHint: motherHint));
    }
    for (final nested in batch.nestedCommands) {
      await _collectResolvedBundle(nested, bundle, depth: depth + 1, motherHint: motherHint);
    }
  }

  Future<void> _resolvePageRulePayload(
    String payload,
    _ResolvedImportBundle bundle, {
    String? motherHint,
  }) async {
    String raw = payload.trim();
    String? effectiveHint = motherHint;

    final b64Match = RegExp(
      r'^(?:base64:\/\/|rule:\/\/)(?:@([^@\r\n]+)@)?([a-zA-Z0-9+/=_\-\r\n\s]+)$',
      caseSensitive: false,
    ).firstMatch(raw);
    if (b64Match != null) {
      final h = b64Match.group(1)?.trim();
      if (h != null && h.isNotEmpty) effectiveHint = h;
      raw = RuleCloudPasteResolver.safeDecodeBase64(b64Match.group(2)!) ?? raw;
    }

    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      bundle.pageRules.add((pageJson: Map<String, dynamic>.from(decoded), motherHint: effectiveHint));
    } else if (decoded is List) {
      for (final item in decoded) {
        if (item is Map) {
          bundle.pageRules.add((pageJson: Map<String, dynamic>.from(item), motherHint: effectiveHint));
        }
      }
    }
  }

  String? _extractMotherHint(String prefix) {
    final m1 = RegExp(r'小程序【([^】]+)】').firstMatch(prefix);
    if (m1 != null && m1.group(1)!.trim().isNotEmpty) return m1.group(1)!.trim();
    final m2 = RegExp(r'(?:母体|主程序|小程序)[：:]\s*([^\r\n]+)').firstMatch(prefix);
    if (m2 != null && m2.group(1)!.trim().isNotEmpty) return m2.group(1)!.trim();
    return null;
  }

  List<HikerRule> _deduplicateRules(List<HikerRule> rules) {
    final map = <String, HikerRule>{};
    for (final r in rules) {
      final key = r.id.isNotEmpty ? r.id : r.title;
      map[key] = r;
    }
    return map.values.toList();
  }

  String _buildImportSummary({
    required List<HikerRule> mainRules,
    required int subSuccessCount,
    required List<String> subMessages,
    required List<String> errors,
  }) {
    final parts = <String>[];
    if (mainRules.length == 1) {
      parts.add('成功导入小程序: ${mainRules.first.title}');
    } else if (mainRules.length > 1) {
      parts.add('成功批量导入 ${mainRules.length} 个小程序规则');
    }

    if (subSuccessCount == 1 && mainRules.isEmpty && subMessages.isNotEmpty) {
      parts.add(subMessages.first);
    } else if (subSuccessCount > 0) {
      parts.add('注入 $subSuccessCount 项子口令/依赖');
    }

    if (errors.isNotEmpty) {
      parts.add('跳过 ${errors.length} 条无效项');
    }
    return parts.join('；');
  }
}
