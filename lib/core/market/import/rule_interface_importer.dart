import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../../domain/models/rule.dart';
import '../../database/app_database.dart';
import '../../engine/js_engine.dart';
import '../rule_subcommand_importer.dart';
import 'juyue_direct_importer.dart';
import 'rule_import_models.dart';

/// 海阔视界子接口扩展口令 (@import= 钩子) 导入协调器
class RuleInterfaceImporter {
  RuleInterfaceImporter._();

  static Future<RuleImportResult> importRuleInterface(
    String text, {
    required VoidCallback onRuleChanged,
  }) async {
    try {
      final importMatch = RegExp(
        r'^(.*?)@import=\s*(?:(?:\.|\*|#)?js:\s*)?(.*)$',
        dotAll: true,
      ).firstMatch(text);
      if (importMatch == null) {
        return RuleImportResult(success: false, message: '未能识别 @import= 接口口令指令');
      }

      final contentPart = importMatch.group(1)!.trim();
      final importCode =
          HikerJsEngine.cleanJsCodePrefix(importMatch.group(2)!.trim());

      final targetRule = _extractTargetRule(importCode, contentPart);
      if (targetRule.isEmpty) {
        return RuleImportResult(
          success: false,
          message: '未能从口令中提取到有效的母体小程序名称',
        );
      }

      final title = _extractInterfaceTitle(contentPart, targetRule);
      final motherRule = await _findMotherRule(targetRule);
      if (motherRule == null) {
        return RuleImportResult(
          success: false,
          message:
              '此接口依赖母体小程序「$targetRule」，请先在规则管理中导入「$targetRule」单体小程序后再导入此接口。',
        );
      }

      bool handledDirect = false;
      String directMessage = '';

      if (contentPart.contains('\$')) {
        final passParts = contentPart.split('\$');
        final typeTag = passParts.length >= 3 ? passParts[2].trim().toLowerCase() : '';
        if (typeTag == 'a' || typeTag == 'b') {
          final outcome = await RuleSubcommandImporter.importRuleInterfaceCommand(
            text,
            preferredMother: motherRule,
          );
          if (outcome.success) {
            onRuleChanged();
            return RuleImportResult(
              success: true,
              rules: [outcome.affectedMother ?? motherRule],
              message: outcome.message,
            );
          }
          return RuleImportResult(success: false, message: outcome.message);
        }
      }

      if (!handledDirect &&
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

      if (!handledDirect) {
        final engine = HikerJsEngine(rule: motherRule);
        await engine.initSandbox(
          currentUrl:
              'hiker://page/import?rule=${Uri.encodeComponent(motherRule.title)}',
          input: contentPart,
          page: 1,
        );

        String execCode = '';
        final importPageRule = engine.getSubPageRule('import');
        if (importPageRule != null && importPageRule.isNotEmpty) {
          final safePass = jsonEncode(contentPart);
          execCode =
              'js:(function() { var fn = (function() { $importPageRule\n; return \$.exports; })(); if (typeof fn === "function") { return fn($safePass); } })();';
        } else if (importCode.isNotEmpty) {
          execCode = 'js:$importCode';
        }

        if (execCode.isNotEmpty) {
          await engine.executeCode(execCode);
        }
        directMessage = '成功导入「$title」到母体小程序「${motherRule.title}」';
      }

      onRuleChanged();
      return RuleImportResult(
        success: true,
        rules: [motherRule],
        message: directMessage,
      );
    } catch (e) {
      debugPrint('[RuleImportService] 子接口扩展导入异常: $e');
      return RuleImportResult(success: false, message: '接口导入失败: $e');
    }
  }

  static String _extractTargetRule(String importCode, String contentPart) {
    String targetRule = '';
    final ruleMatch = RegExp(
      r'''[?&]rule=(?:['"]\s*\+\s*['"]?|['"]?)([^'"&;\s()]+)['"]?''',
    ).firstMatch(importCode);
    if (ruleMatch != null && ruleMatch.group(1) != null) {
      try {
        targetRule = Uri.decodeComponent(ruleMatch.group(1)!.trim());
      } catch (_) {
        targetRule = ruleMatch.group(1)!.trim();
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
