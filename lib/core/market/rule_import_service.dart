import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../engine/isolate/isolate_warm_pool.dart';
import '../kit/slot_auto_mount_helper.dart';
import '../kit/workspace_kit_applier.dart';
import '../kit/workspace_kit_models.dart';
import '../sync/cloud_sync_doc_service.dart';
import '../toolkits/capability_base_registry.dart';
import '../toolkits/source_pool_share_codec.dart';
import 'import/juyue_template_host.dart';
import 'import/rule_command_classifier.dart';
import 'import/rule_group_recommender.dart';
import 'import/rule_import_models.dart';
import 'import/rule_interface_importer.dart';
import 'import/rule_media_externalizer.dart';
import 'import/rule_text_resolver.dart';
import 'import/rule_token_scanner.dart';
import 'market_index_cache.dart';
import 'market_service.dart';
import 'rule_command_splitter.dart';
import 'hiker_adblock_token_parser.dart';
import '../browser/hiker_ad_blocker.dart';
import 'rule_merge_strategy.dart';
import 'rule_repo_auto_registrar.dart';

export 'import/rule_group_recommender.dart';
export 'import/rule_import_models.dart';

/// 海阔视界 (HikerView) 规则口令与云剪贴板全能解析引擎
class RuleImportService {
  static final RuleImportService instance = RuleImportService._init();
  RuleImportService._init();

  /// 全局规则更新响应式总线（通知主页、搜索页、弹窗联动刷新）
  static final RuleChangeNotifier changeNotifier = RuleChangeNotifier();

  /// 智能嗅探文本是否为可解析的海阔规则口令或云剪切板短口令
  bool isRuleCommand(String rawInput) =>
      RuleCommandClassifier.isRuleCommand(rawInput);

  /// 从口令中提取小程序名称（用于弹窗提示用户）
  String extractRuleTitlePreview(String rawInput) =>
      RuleCommandClassifier.extractRuleTitlePreview(rawInput);

  /// 获取口令分类徽章文案
  String getRuleKindBadge(String rawInput) =>
      RuleCommandClassifier.getRuleKindBadge(rawInput);

  static final RegExp _mainRuleTagNameReg = RegExp(
    r'^(?:home_rule(?:_v2|_url)?|my_home(?:_theme|_element)?|rule(?:_v2)?)$',
    caseSensitive: false,
  );

  /// 精准判定输入单元是否为独立的 `@import=` 子接口扩展口令（严禁劫持完整 JSON/主程序规则内脚本文本）
  static bool _isStandaloneImportInterfaceUnit(String unit) {
    final t = unit.trim();
    if (!t.toLowerCase().contains('@import=')) return false;
    if (t.startsWith('dcapp1:') || t.startsWith('dcapp1j:')) return false;
    if (RuleCommandSplitter.tryParseJsonPayload(t) != null) return false;
    final tags = RuleTokenScanner.findTagMatches(t);
    if (tags.any((m) => _mainRuleTagNameReg.hasMatch(m.tag))) return false;
    return RuleCommandSplitter.hasImportCommandPattern(t);
  }

  /// 核心入口：解析单条或批量混合口令并入库（默认绝不自动切换激活规则或触发跳转）
  Future<RuleImportResult> parseAndImport(
    String rawInput, {
    String? targetGroup,
    bool useAutoGroupRecommendation = false,
    bool activateImported = false,
    int depth = 0,
    String? ruleFilesDirectory,
    String? originKind,
    String? originCode,
    String? titleOverride,
    RuleImportConflictResolver? onImportConflict,
  }) async {
    final text = rawInput.trim();
    if (text.isEmpty) {
      return RuleImportResult(success: false, message: '输入内容为空');
    }

    final decodedKit = WorkspaceKitCodec.tryDecode(text);
    if (decodedKit != null) {
      final res = await WorkspaceKitApplier.apply(decodedKit);
      changeNotifier.notifyRuleChanged();
      return RuleImportResult(
        success: res.ok,
        rules: const [],
        message: res.message,
        warnings: res.warnings,
      );
    }

    final adblock = HikerAdblockTokenParser.parse(text);
    if (adblock != null) {
      for (final ruleLine in adblock.rules) {
        await HikerAdBlocker.instance.addRule(ruleLine);
      }
      return RuleImportResult(
        success: true,
        rules: const [],
        message: '已识别并导入${adblock.label}（共 ${adblock.rules.length} 条）',
      );
    }

    final sourceShare = await SourcePoolShareCodec.tryImportPlazaSourceShare(text);
    if (sourceShare != null) {
      return RuleImportResult(
        success: sourceShare.ok,
        rules: const [],
        message: sourceShare.message,
      );
    }

    final units = RuleCommandSplitter.splitCommandUnits(text);
    if (units.length == 1 && !_isStandaloneImportInterfaceUnit(units.first)) {
      final single = units.first.trim();
      if (single.startsWith('http://') || single.startsWith('https://')) {
        final inspected = await RuleRepoAutoRegistrar.inspectUrlAsRepoIndex(single);
        if (inspected.repo != null) {
          final repo = inspected.repo!;
          final reg = await RuleRepoAutoRegistrar.registerOrActivate(
            url: repo.url,
            name: repo.name,
            description: repo.description,
          );
          changeNotifier.notifyRuleChanged();
          final countHint = repo.ruleCount > 0 ? '（含 ${repo.ruleCount} 条规则）' : '';
          final verb = reg.created ? '并自动添加到规则仓库源' : '，已在规则仓库源中置为当前源';
          return RuleImportResult(
            success: true,
            rules: const [],
            message: '已识别规则仓库「${reg.source.name}」$countHint$verb',
          );
        }
        if (inspected.fetchedText != null && inspected.fetchedText!.isNotEmpty) {
          units[0] = inspected.fetchedText!;
        }
      } else if (single.startsWith('{')) {
        final meta = RuleRepoAutoRegistrar.detectRepoMetadataFromJson(
          single,
          sourceUrl: 'local://repo-index.json',
        );
        if (meta != null) {
          return RuleImportResult(
            success: false,
            message: '检测到规则仓库索引 JSON，请粘贴规则仓库的 HTTP(S) 索引直链以添加到规则仓库源',
          );
        }
      }
    }

    if (units.length == 1 && _isStandaloneImportInterfaceUnit(units.first)) {
      final res = await RuleInterfaceImporter.importRuleInterface(
        units.first,
        onRuleChanged: changeNotifier.notifyRuleChanged,
        ruleFilesDirectory: ruleFilesDirectory,
        depth: depth,
        onRecursiveImport: (nestedRaw, nextDepth) => parseAndImport(
          nestedRaw,
          targetGroup: targetGroup,
          useAutoGroupRecommendation: useAutoGroupRecommendation,
          activateImported: activateImported,
          depth: nextDepth,
          ruleFilesDirectory: ruleFilesDirectory,
          onImportConflict: onImportConflict,
        ),
      );
      if (activateImported &&
          res.success &&
          res.rules.isNotEmpty &&
          res.targetPageUrl == null) {
        await AppDatabase.instance.setActiveRuleId(res.rules.first.id);
      }
      return res;
    }

    try {
      final parsedRules = <HikerRule>[];
      final importedInterfaces = <HikerRule>[];
      final warnings = <String>[];
      final regularUnits = <String>[];

      for (final unit in units) {
        if (_isStandaloneImportInterfaceUnit(unit)) {
          final subRes = await RuleInterfaceImporter.importRuleInterface(
            unit,
            onRuleChanged: () {},
            ruleFilesDirectory: ruleFilesDirectory,
            depth: depth,
          );
          if (subRes.success) {
            importedInterfaces.addAll(subRes.rules);
          } else {
            warnings.add(subRes.message);
          }
        } else {
          regularUnits.add(unit);
        }
      }

      if (regularUnits.isNotEmpty) {
        final batch = await RuleTextResolver.resolveBatchWithErrors(
          regularUnits.length == 1 ? regularUnits.first : regularUnits.join('\n'),
        );
        parsedRules.addAll(batch.rules);
        warnings.addAll(batch.errors);
      }

      if (parsedRules.isEmpty && importedInterfaces.isEmpty) {
        return RuleImportResult(
          success: false,
          message: warnings.isNotEmpty ? warnings.first : '未能识别出有效的小程序或扩展规则',
          warnings: warnings,
        );
      }

      final availableGroups = (targetGroup != null || useAutoGroupRecommendation)
          ? await AppDatabase.instance.getAllRuleGroups()
          : const <String>[];
      final existingRules = useAutoGroupRecommendation
          ? await AppDatabase.instance.getAllRuleMetadata()
          : const <HikerRule>[];

      final mergedRules = <HikerRule>[];
      for (final parsedRule in parsedRules) {
        var rule = parsedRule;
        final overrideTitle = titleOverride?.trim() ?? '';
        if (overrideTitle.isNotEmpty &&
            parsedRules.length == 1 &&
            overrideTitle != rule.title.trim()) {
          rule = await _renameImportedRuleForNewTitle(rule, overrideTitle);
        }
        var existingById = rule.id.isNotEmpty ? await AppDatabase.instance.getRuleById(rule.id) : null;
        var existingByTitle = await AppDatabase.instance.getRuleByTitle(rule.title);
        final hasTitleConflict = existingByTitle != null;
        final hasIdTitleMismatch = existingById != null &&
            existingById.title.trim() != rule.title.trim();
        var forceNewRule = false;
        if ((hasTitleConflict || hasIdTitleMismatch) && onImportConflict != null) {
          final suggestedTitle = await _suggestUniqueTitle(rule.title);
          final resolution = await onImportConflict(RuleImportConflict(
            incoming: rule,
            existingByTitle: existingByTitle,
            existingById: existingById,
            suggestedTitle: suggestedTitle,
          ));
          if (resolution == null ||
              resolution.action == RuleImportConflictAction.cancel) {
            return RuleImportResult(
              success: false,
              cancelled: true,
              message: '已取消导入',
            );
          }
          if (resolution.action == RuleImportConflictAction.renameAsNew) {
            final newTitle = (resolution.newTitle ?? '').trim();
            final error = await _validateNewRuleTitle(newTitle);
            if (error != null) {
              return RuleImportResult(success: false, message: error);
            }
            rule = await _renameImportedRuleForNewTitle(rule, newTitle);
            existingById = null;
            existingByTitle = null;
            forceNewRule = true;
          }
        } else if (!hasTitleConflict && hasIdTitleMismatch) {
          // 无 UI 回调的后台导入遇到“同 ID 不同名”：按新标题重新生成 ID，保留原规则不被覆盖
          rule = await _renameImportedRuleForNewTitle(rule, rule.title);
          existingById = null;
          forceNewRule = true;
        } else if (hasTitleConflict && hasIdTitleMismatch) {
          // 同标题规则与同 ID 规则指向不同记录时，以同标题规则为更新目标，严禁覆盖错规则
          existingById = existingByTitle;
        }
        final effectiveExistingById = forceNewRule ? null : existingById;
        final effectiveExistingByTitle = forceNewRule ? null : existingByTitle;
        final idCollidesWithOtherType =
            effectiveExistingById != null && effectiveExistingById.isDeepApp != rule.isDeepApp;
        final titleCollidesWithOtherType =
            effectiveExistingByTitle != null && effectiveExistingByTitle.isDeepApp != rule.isDeepApp;
        final existing = idCollidesWithOtherType
            ? (titleCollidesWithOtherType ? null : effectiveExistingByTitle)
            : (effectiveExistingById ??
                (titleCollidesWithOtherType ? null : effectiveExistingByTitle));
        final incomingSafe = ((idCollidesWithOtherType || titleCollidesWithOtherType) &&
                existing == null &&
                rule.id.isNotEmpty)
            ? rule.copyWith(id: '${rule.id}_${rule.isDeepApp ? "deep" : "hiker"}')
            : rule;
        final resolvedGroup = RuleGroupRecommender.resolveEffectiveGroupForImport(
          incomingSafe,
          existing: existing,
          targetGroup: targetGroup,
          useAutoGroupRecommendation: useAutoGroupRecommendation,
          availableGroups: availableGroups,
          existingRules: existingRules,
        );
        final merged = RuleMergeStrategy.merge(
          incoming: incomingSafe.copyWith(group: resolvedGroup),
          existing: existing,
        );
        final effectiveRule = (targetGroup != null && targetGroup.trim().isNotEmpty)
            ? merged.copyWith(group: targetGroup.trim())
            : merged;
        mergedRules.add(await RuleMediaExternalizer.externalizeIfNeeded(effectiveRule));
      }
      await AppDatabase.instance.insertOrUpdateRulesBatch(mergedRules);
      final registeredBases = <String>[];
      for (final r in mergedRules) {
        HikerIsolateWarmPool.instance.invalidateRule(r.title);
        if (r.isDeepApp && (r.sourceJson?.trim().isNotEmpty ?? false)) {
          try {
            final decoded = jsonDecode(r.sourceJson!);
            if (decoded is Map) {
              final rawMap = Map<String, dynamic>.from(decoded);
              if (DeepAppPackage.isValidJson(rawMap)) {
                await MarketIndexCache.syncDeepAppIfApplicable(rawMap);
              }
              final appMap = rawMap['app'] is Map ? rawMap['app'] as Map : const {};
              final typeLower = (r.type ?? '').trim().toLowerCase();
              final isCap = rawMap['capabilityBase'] == true ||
                  appMap['capabilityBase'] == true ||
                  appMap['hiddenInLauncher'] == true ||
                  '${appMap['kind'] ?? ''}'.trim().toLowerCase() == 'capability' ||
                  typeLower == 'capability' ||
                  typeLower == 'capability_base';
              if (isCap) {
                final roles = rawMap['roles'] is List
                    ? (rawMap['roles'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList()
                    : const <String>[];
                await CapabilityBaseRegistry.instance.registerRule(
                  r,
                  extraRoles: roles,
                  description: '${appMap['description'] ?? rawMap['description'] ?? ''}'.trim(),
                  source: 'import',
                );
                registeredBases.add(r.title);
              }
            }
          } catch (_) {}
          DslIsolateExecutor().evictPipelineCache(r.id);
        }
      }
      MarketService.instance.invalidateCache();

      final allImported = <HikerRule>[...mergedRules, ...importedInterfaces];
      if (activateImported && allImported.isNotEmpty) {
        await AppDatabase.instance.setActiveRuleId(allImported.first.id);
      }
      await DslAppRepository.syncContributions(
        changedRules: mergedRules,
        syncAllRuleSources: false,
      );
      String autoMountNote = '';
      if (mergedRules.isNotEmpty) {
        final report = await SlotAutoMountHelper.applyPostInstallDefaults(
          installedProviderIds: mergedRules.map((r) => r.id).toSet(),
        );
        final summary = report.buildFriendlySummary();
        if (summary.isNotEmpty) autoMountNote = '（$summary）';
      }

      // 仅对单条规则导入记录轻量来源引用（显式传入优先，否则仅从单行引用口令自动识别；含密钥 URL 会被内部拦截）
      if (mergedRules.length == 1) {
        final explicitCode = (originCode ?? '').trim();
        final explicitKind = (originKind ?? '').trim();
        final detected = (explicitCode.isNotEmpty && explicitKind.isNotEmpty)
            ? (kind: explicitKind, code: explicitCode)
            : CloudSyncIndexHelper.detectOriginFromInput(text);
        if (detected != null) {
          try {
            await CloudSyncDocService.instance.recordRuleOrigin(
              mergedRules.first,
              originKind: detected.kind,
              originCode: detected.code,
            );
          } catch (_) {}
        }
      }

      changeNotifier.notifyRuleChanged();

      final warnSuffix = warnings.isNotEmpty ? '（另有 ${warnings.length} 条解析失败）' : '';
      final String summaryMsg;
      if (mergedRules.length == 1 && importedInterfaces.isEmpty) {
        summaryMsg = registeredBases.isNotEmpty
            ? '成功导入并注册能力底座: ${mergedRules.first.title}$autoMountNote$warnSuffix'
            : '成功导入小程序: ${mergedRules.first.title}$autoMountNote$warnSuffix';
      } else {
        summaryMsg = '成功批量导入 ${allImported.length} 个规则/接口$autoMountNote$warnSuffix';
      }
      return RuleImportResult(
        success: true,
        rules: allImported,
        message: summaryMsg,
        warnings: warnings,
      );
    } catch (e) {
      debugPrint('[RuleImportService] 解析导入异常: $e');
      return RuleImportResult(success: false, message: '规则导入失败: $e');
    }
  }

  /// 递归多层解包，最终提纯出 HikerRule 列表
  Future<List<HikerRule>> resolveRulesFromText(String input, {int depth = 0}) =>
      RuleTextResolver.resolveRulesFromText(input, depth: depth);

  /// 为“另存为新规则 / 复制规则”场景生成唯一的候选标题（仅检查标题占用）。
  static Future<String> suggestUniqueRuleTitle(String rawTitle) =>
      _suggestUniqueTitle(rawTitle);

  /// 校验新建规则标题是否合法且未被占用。
  static Future<String?> validateNewRuleTitle(String title) =>
      _validateNewRuleTitle(title);

  /// 按新标题重建规则副本的 ID 与 sourceJson 元数据，不改动原规则。
  static Future<HikerRule> rekeyRuleForNewTitle(
    HikerRule rule,
    String newTitle,
  ) =>
      _renameImportedRuleForNewTitle(rule, newTitle);

  static Future<String> _suggestUniqueTitle(String rawTitle) async {
    final base = rawTitle.trim().isEmpty ? '未命名规则' : rawTitle.trim();
    for (var i = 1; i <= 200; i++) {
      final candidate = i == 1 ? base : '$base ($i)';
      final byTitle = await AppDatabase.instance.getRuleByTitle(candidate);
      if (byTitle == null) return candidate;
    }
    return '$base (${DateTime.now().millisecondsSinceEpoch})';
  }

  static Future<String?> _validateNewRuleTitle(String title) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) return '规则名称不能为空';
    if (cleanTitle == '未命名规则') return '请填写有效的规则名称';
    final sameTitle = await AppDatabase.instance.getRuleByTitle(cleanTitle);
    if (sameTitle != null) {
      return '规则名称「$cleanTitle」已存在，请修改名称';
    }
    return null;
  }

  /// 按标题派生唯一 ID：历史数据的 id 可能恰好等于新标题的稳定哈希（例如原名 missav 的旧 ID
  /// 实际来自旧标题 𝐌𝐢𝐬𝐬𝐀𝐕本地），因此标题唯一但稳定 ID 冲突时追加序号避开已有主键。
  static Future<String> _resolveUniqueRuleId(String cleanTitle) async {
    final baseId = HikerRule.generateStableId(cleanTitle);
    if (await AppDatabase.instance.getRuleById(baseId) == null) return baseId;
    for (var i = 2; i <= 999; i++) {
      final candidate = '${baseId}_$i';
      if (await AppDatabase.instance.getRuleById(candidate) == null) {
        return candidate;
      }
    }
    return '${baseId}_${DateTime.now().microsecondsSinceEpoch}';
  }

  static Future<HikerRule> _renameImportedRuleForNewTitle(
    HikerRule rule,
    String rawTitle,
  ) async {
    final cleanTitle = rawTitle.trim();
    final newId = await _resolveUniqueRuleId(cleanTitle);
    var sourceJson = rule.sourceJson;
    if (sourceJson != null && sourceJson.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(sourceJson);
        if (decoded is Map) {
          final map = Map<String, dynamic>.from(decoded);
          var changed = false;
          for (final key in const ['title', 'rule_name', 'name', 'ruleName']) {
            if (map.containsKey(key)) {
              map[key] = cleanTitle;
              changed = true;
            }
          }
          for (final key in const ['id', 'rule_id', 'ruleId']) {
            if (map.containsKey(key)) {
              map[key] = newId;
              changed = true;
            }
          }
          if (map['app'] is Map) {
            final app = Map<String, dynamic>.from(map['app'] as Map);
            if (app.containsKey('name')) {
              app['name'] = cleanTitle;
              map['app'] = app;
              changed = true;
            }
          }
          if (changed) sourceJson = jsonEncode(map);
        }
      } catch (_) {}
    }
    return rule.copyWith(
      id: newId,
      title: cleanTitle,
      sourceJson: sourceJson,
    );
  }

  @visibleForTesting
  static HikerRule createJuyueTemplateHostRuleForTest() =>
      JuyueTemplateHost.createTemplateHostRule();

  @visibleForTesting
  static String buildJuyueTemplatedFindRuleForTest(String code) =>
      JuyueTemplateHost.buildTemplatedFindRule(code);

  @visibleForTesting
  static String buildJuyueTemplatedSearchRuleForTest(String code) =>
      JuyueTemplateHost.buildTemplatedSearchRule(code);

  @visibleForTesting
  static String buildJuyueTemplatedDetailRuleForTest(
          String code, String subType) =>
      JuyueTemplateHost.buildTemplatedDetailRule(code, subType);
}
