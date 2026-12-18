import 'package:flutter/foundation.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../database/app_database.dart';
import '../../engine/bridge/engine_filesystem_bridge.dart';
import '../../engine/hiker_isolate_runner.dart';
import '../../engine/hiker_ui_actions.dart';
import '../../engine/isolate/isolate_warm_pool.dart';
import '../../engine/js_engine.dart';
import '../rule_subcommand_importer.dart';
import 'auto_import_result_dispatcher.dart';
import 'juyue_direct_importer.dart';
import 'rule_command_classifier.dart';
import 'rule_import_models.dart';

/// 海阔视界子接口扩展口令 (@import= 钩子) 导入协调器
class RuleInterfaceImporter {
  RuleInterfaceImporter._();

  static Future<RuleImportResult> importRuleInterface(
    String text, {
    required VoidCallback onRuleChanged,
    String? ruleFilesDirectory,
    int depth = 0,
    Future<RuleImportResult> Function(String rawInput, int nextDepth)?
        onRecursiveImport,
  }) async {
    try {
      final importMatch = RegExp(
        r'^(.*?)@import=\s*(?:(?:\.|\*|#)?js:\s*)?(.*)$',
        dotAll: true,
      ).firstMatch(text);
      if (importMatch == null) {
        return RuleImportResult(success: false, message: '未能识别 @import= 接口口令指令');
      }

      final rawPrefix = importMatch.group(1)!;
      final contentPart =
          AutoImportResultDispatcher.extractEffectiveInput(rawPrefix);
      final importCode =
          HikerJsEngine.cleanJsCodePrefix(importMatch.group(2)!.trim());

      final targetRule = _extractTargetRule(importCode, contentPart);
      final bool hasRealMother = targetRule.isNotEmpty;
      HikerRule? motherRule;
      if (hasRealMother) {
        motherRule = await _findMotherRule(targetRule);
        if (motherRule == null) {
          return RuleImportResult(
            success: false,
            message:
                '此接口依赖母体小程序「$targetRule」，请先在规则管理中导入「$targetRule」单体小程序后再导入此接口。',
          );
        }
      } else {
        motherRule = HikerRule(
          id: '__auto_import_runner__',
          title: '云口令',
          url: 'hiker://empty',
        );
      }

      final title = _extractInterfaceTitle(contentPart, motherRule.title);

      if (hasRealMother && contentPart.contains('\$')) {
        final passParts = contentPart.split('\$');
        final typeTag =
            passParts.length >= 3 ? passParts[2].trim().toLowerCase() : '';
        if (typeTag == 'a' || typeTag == 'b') {
          final outcome = await RuleSubcommandImporter.importRuleInterfaceCommand(
            text,
            preferredMother: motherRule,
            ruleFilesDirectory: ruleFilesDirectory,
          );
          if (outcome.success) {
            onRuleChanged();
            return RuleImportResult(
              success: true,
              rules: [outcome.affectedMother ?? motherRule],
              message: outcome.message,
              targetPageUrl: outcome.targetPageUrl,
            );
          }
          return RuleImportResult(success: false, message: outcome.message);
        }
      }

      if (hasRealMother &&
          (contentPart.contains('￥') ||
              contentPart.contains('聚阅接口') ||
              motherRule.title.contains('聚阅'))) {
        final juyueRes = await JuyueDirectImporter.importDirect(
          text: text,
          contentPart: contentPart,
          motherRule: motherRule,
          title: title,
        );
        if (juyueRes != null && juyueRes.success) {
          onRuleChanged();
          return juyueRes;
        }
      }

      final pagePath = _extractTargetPagePath(importCode) ?? 'import';
      final engine = HikerIsolateRunner(
        rule: motherRule,
        ruleFilesDirectory: ruleFilesDirectory,
      );
      List<RuleItem> resultItems = const [];
      List<HikerUiAction> uiActions = const [];
      try {
        await engine.initSandbox(
          currentUrl:
              'hiker://page/$pagePath?rule=${Uri.encodeComponent(motherRule.title)}',
          input: contentPart,
          page: 1,
          prefetchUrl: false,
        );
        final importPageRule =
            hasRealMother ? await engine.getSubPageRule(pagePath) : null;
        final execCode = AutoImportResultDispatcher.buildExecutionCode(
          importCode: importCode,
          importPageRule: importPageRule,
          inputText: contentPart,
        );
        if (execCode.isNotEmpty) {
          resultItems = await engine.executeCode(execCode);
          uiActions = List<HikerUiAction>.from(engine.collectedUiActions);
        }
      } finally {
        engine.dispose();
        await HikerIsolateRunner.drainStorageWrites();
      }

      EngineFileSystemBridge.invalidateDirCache();
      if (hasRealMother) {
        HikerIsolateWarmPool.instance.invalidateRule(motherRule.title);
      }

      final outcome = AutoImportResultDispatcher.inspectOutcome(
        resultItems: resultItems,
        uiActions: uiActions,
      );

      if (outcome.errorMessage != null) {
        return RuleImportResult(success: false, message: outcome.errorMessage!);
      }

      if (outcome.targetPageUrl != null) {
        final pageUrl = outcome.targetPageUrl!;
        HikerRule? pageMother = hasRealMother ? motherRule : null;
        if (pageUrl.startsWith('hiker://page/')) {
          final explicitRule = _extractTargetRule(pageUrl, '');
          if (explicitRule.isNotEmpty &&
              (pageMother == null || explicitRule != pageMother.title)) {
            pageMother = await _findMotherRule(explicitRule);
            if (pageMother == null) {
              return RuleImportResult(
                success: false,
                message: '未找到目标母体小程序「$explicitRule」，请先导入该主程序。',
              );
            }
          }
          if (pageMother == null) {
            return RuleImportResult(
              success: false,
              message: '返回子页面路由缺少有效的母体小程序: $pageUrl',
            );
          }
        }
        onRuleChanged();
        return RuleImportResult(
          success: true,
          rules: pageMother != null ? [pageMother] : const [],
          message: pageMother != null
              ? '已接收「$title」，正在打开「${pageMother.title}」导入页面'
              : '正在打开云口令页面',
          targetPageUrl: pageUrl,
        );
      }

      if (outcome.returnedText != null &&
          depth < 2 &&
          outcome.returnedText != text.trim() &&
          onRecursiveImport != null &&
          RuleCommandClassifier.isRuleCommand(outcome.returnedText!)) {
        return await onRecursiveImport(outcome.returnedText!, depth + 1);
      }

      onRuleChanged();
      if (outcome.isToastOnly) {
        return RuleImportResult(
          success: true,
          rules: const [],
          message: outcome.toastMessage ?? '云口令导入成功',
        );
      }

      final msg = outcome.toastMessage?.isNotEmpty == true
          ? outcome.toastMessage!
          : (hasRealMother
              ? '成功导入「$title」到母体小程序「${motherRule.title}」'
              : '云口令执行成功');
      return RuleImportResult(
        success: true,
        rules: hasRealMother ? [motherRule] : const [],
        message: msg,
      );
    } catch (e) {
      debugPrint('[RuleImportService] 子接口扩展导入异常: $e');
      return RuleImportResult(success: false, message: '接口导入失败: $e');
    }
  }

  static String? _extractTargetPagePath(String importCode) {
    final m =
        RegExp(r'''hiker:\/\/page\/([^?'"&\s()#]+)''').firstMatch(importCode);
    return m?.group(1)?.trim();
  }

  @visibleForTesting
  static String extractTargetRuleForTest(String importCode, String contentPart) =>
      _extractTargetRule(importCode, contentPart);

  static String _sanitizeRuleToken(String raw) {
    var s = raw.trim();
    try {
      s = Uri.decodeComponent(s).trim();
    } catch (_) {}
    return s.replaceAll(RegExp(r'''^[\s\\"'`]+|[\s\\"'`]+$'''), '').trim();
  }

  static String _extractTargetRule(String importCode, String contentPart) {
    String targetRule = '';
    final ruleMatch = RegExp(
      r'''[?&]rule=(?:['"]\s*\+\s*['"]?|['"]?)([^'"\\&;\s()#]+)['"]?''',
    ).firstMatch(importCode);
    if (ruleMatch != null && ruleMatch.group(1) != null) {
      targetRule = _sanitizeRuleToken(ruleMatch.group(1)!);
    }
    if (targetRule.isEmpty) {
      final fnMatch = RegExp(
        r'''(?:getRule|findRule)\(\s*\\?['"]([^'"\\]+)\\?['"]\s*\)''',
      ).firstMatch(importCode);
      if (fnMatch != null && fnMatch.group(1)!.trim().isNotEmpty) {
        targetRule = _sanitizeRuleToken(fnMatch.group(1)!);
      }
    }
    if (targetRule.isEmpty && contentPart.isNotEmpty) {
      final cpMatch = RegExp(
        r'(?:云口令[：:]|母体[：:]|小程序[：:])?([a-zA-Z0-9_\u4e00-\u9fa5\.\·]{1,25})接口',
      ).firstMatch(contentPart);
      if (cpMatch != null) targetRule = cpMatch.group(1)!.trim();
    }
    return targetRule;
  }

  static String _extractInterfaceTitle(String contentPart, String targetRule) {
    final countMatch = RegExp(
      r'(?:共|包含)?(?:[「\[\(（])?(\d+)(?:[」\]\)）])?条',
    ).firstMatch(contentPart);
    final countBadge = countMatch != null ? ' (${countMatch.group(1)}条)' : '';
    var titleCandidate =
        contentPart.split(RegExp(r'[,，;；\s\r\n]+\$'))[0].trim();
    titleCandidate = titleCandidate
        .replaceAll(RegExp(r'\$[a-zA-Z0-9_\u4e00-\u9fa5\.\/]+\$b?'), '')
        .replaceAll(RegExp(r'\$[a-zA-Z0-9+/=_-]{4,}'), '')
        .replaceAll(RegExp(r'https?:\/\/[^\s]+'), '')
        .replaceAll(
          RegExp(r'复制(?:整条)?口令(?:打开(?:软件|海阔视界|app))?(?:就会|即可)?(?:自动)?导入'),
          '',
        )
        .replaceAll(RegExp(r'[，,。！!；;\s]+共[「\[\(（]?\d+[」\]\)）]?条'), '')
        .replaceAll(RegExp(r'^[，,。！!；;:\s]+|[，,。！!；;:\s]+$'), '')
        .trim();
    return titleCandidate.isNotEmpty
        ? titleCandidate + countBadge
        : '$targetRule扩展接口';
  }

  static Future<HikerRule?> _findMotherRule(String targetRule) async {
    final allRules = await AppDatabase.instance.getAllRules();
    for (final r in allRules) {
      if (r.title == targetRule) return r;
    }
    for (final r in allRules) {
      if (r.title.contains(targetRule) || targetRule.contains(r.title)) return r;
    }
    return null;
  }
}
