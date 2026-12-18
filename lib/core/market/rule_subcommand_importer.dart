import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../database/app_database.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../engine/hiker_isolate_runner.dart';
import '../engine/hiker_ui_actions.dart';
import '../engine/isolate/isolate_warm_pool.dart';
import '../engine/js_engine.dart';
import '../network/http_client.dart';
import 'import/auto_import_result_dispatcher.dart';
import 'rule_cloud_paste_resolver.dart';

/// 子口令导入结果
class SubcommandImportOutcome {
  final bool success;
  final HikerRule? affectedMother;
  final String message;
  final String? targetPageUrl;

  const SubcommandImportOutcome({
    required this.success,
    this.affectedMother,
    required this.message,
    this.targetPageUrl,
  });
}

/// 子口令（@import= 扩展接口、page_rule 子页面、js_url/file_url 沙箱依赖）专职导入器
///
/// 彻底打通子口令入库与主程序沙箱真实文件系统的双向链路。
class RuleSubcommandImporter {
  RuleSubcommandImporter._();

  /// 1. 将子页面对象（￥page_rule￥ / 独立子页面 JSON）合并写入母体小程序的 pages 字段
  static Future<SubcommandImportOutcome> importPageRuleToMother({
    required Map<String, dynamic> pageJson,
    String? motherHint,
    HikerRule? preferredMother,
  }) async {
    final pagePath = (pageJson['path'] ?? pageJson['pagePath'] ?? '').toString().trim();
    final pageName = (pageJson['name'] ?? pageJson['title'] ?? pagePath).toString().trim();
    final pageRuleCode = (pageJson['rule'] ?? pageJson['find_rule'] ?? '').toString();

    if (pagePath.isEmpty || pageRuleCode.trim().isEmpty) {
      return const SubcommandImportOutcome(
        success: false,
        message: '子页面口令缺少有效的 path 或 rule 字段',
      );
    }

    final targetTitle = _resolveMotherTitleFromPage(pageJson, motherHint);
    final mother = await _findMotherRule(targetTitle, preferredMother: preferredMother);
    if (mother == null) {
      final hint = targetTitle.isNotEmpty ? '「$targetTitle」' : '目标母体';
      return SubcommandImportOutcome(
        success: false,
        message: '子页面「$pageName」依赖母体小程序$hint，请先导入对应主程序',
      );
    }

    final existingPages = <Map<String, dynamic>>[];
    if (mother.pages != null && mother.pages!.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(mother.pages!);
        if (decoded is List) {
          for (final p in decoded) {
            if (p is Map) existingPages.add(Map<String, dynamic>.from(p));
          }
        }
      } catch (_) {}
    }

    final normalizedPage = Map<String, dynamic>.from(pageJson)
      ..['path'] = pagePath
      ..['name'] = pageName.isNotEmpty ? pageName : pagePath
      ..['rule'] = pageRuleCode;

    final matchIdx = existingPages.indexWhere(
      (p) => (p['path']?.toString().trim() == pagePath) || (pageName.isNotEmpty && p['name']?.toString().trim() == pageName),
    );
    final bool isUpdate = matchIdx >= 0;
    if (isUpdate) {
      existingPages[matchIdx] = normalizedPage;
    } else {
      existingPages.add(normalizedPage);
    }

    final updatedMother = mother.copyWith(pages: jsonEncode(existingPages));
    await AppDatabase.instance.insertOrUpdateRule(updatedMother);
    return SubcommandImportOutcome(
      success: true,
      affectedMother: updatedMother,
      message: '${isUpdate ? '更新' : '注入'}子页面「$pageName」至主程序「${mother.title}」',
    );
  }

  /// 2. 将 js_url / file_url 依赖脚本或静态资源落地至沙箱文件系统（hiker://files/...）
  static Future<SubcommandImportOutcome> importFileOrJsSubcommand({
    required String tag,
    required String payload,
    String? ruleFilesDirectory,
  }) async {
    final trimmed = payload.trim();
    if (trimmed.isEmpty) {
      return const SubcommandImportOutcome(success: false, message: '文件/插件子口令内容为空');
    }

    String savePath = '';
    String content = '';
    String sourceUrl = '';

    // 尝试解码 Base64 包装
    String effectivePayload = trimmed;
    final b64Match = RegExp(r'^base64:\/\/(?:@([^@]+)@)?([a-zA-Z0-9+/=_\-\s]+)$', caseSensitive: false)
        .firstMatch(trimmed);
    if (b64Match != null) {
      final headerName = b64Match.group(1)?.trim() ?? '';
      final decoded = RuleCloudPasteResolver.safeDecodeBase64(b64Match.group(2)!);
      if (decoded != null && decoded.isNotEmpty) {
        effectivePayload = decoded.trim();
        if (headerName.isNotEmpty) savePath = _normalizeSandboxFilePath(headerName, tag);
      }
    }

    // 情况 A: JSON 对象格式 {"file"/"path": "...", "url": "...", "content": "..."}
    if (effectivePayload.startsWith('{') && effectivePayload.endsWith('}')) {
      try {
        final decoded = jsonDecode(effectivePayload);
        if (decoded is Map) {
          final rawPath = (decoded['path'] ?? decoded['file'] ?? decoded['name'] ?? '').toString().trim();
          if (rawPath.isNotEmpty) savePath = _normalizeSandboxFilePath(rawPath, tag);
          content = (decoded['content'] ?? decoded['code'] ?? decoded['rule'] ?? '').toString();
          sourceUrl = (decoded['url'] ?? '').toString().trim();
        }
      } catch (_) {}
    }

    // 情况 B: 标准海阔格式 "文件名@https://..." 或 "hiker://files/...@https://..."
    if (sourceUrl.isEmpty && content.isEmpty) {
      final atUrlMatch = RegExp(r'^([^@\r\n]+)@(https?:\/\/\S+)$').firstMatch(effectivePayload);
      if (atUrlMatch != null) {
        savePath = _normalizeSandboxFilePath(atUrlMatch.group(1)!.trim(), tag);
        sourceUrl = atUrlMatch.group(2)!.trim();
      } else if (effectivePayload.startsWith('http://') || effectivePayload.startsWith('https://')) {
        sourceUrl = effectivePayload.split(RegExp(r'\s+')).first;
        final uri = Uri.tryParse(sourceUrl);
        final seg = (uri != null && uri.pathSegments.isNotEmpty) ? uri.pathSegments.last : 'plugin.js';
        savePath = _normalizeSandboxFilePath(seg, tag);
      }
    }

    if (content.isEmpty && sourceUrl.isNotEmpty) {
      content = await AppHttpClient.instance.fetchText(sourceUrl, timeoutMs: 15000);
    }

    if (savePath.isEmpty || content.isEmpty) {
      return SubcommandImportOutcome(
        success: false,
        message: '未能从 $tag 子口令中解析出有效的文件路径或内容',
      );
    }

    final file = EngineFileSystemBridge.resolveHikerFile(savePath, ruleFilesDirectory: ruleFilesDirectory);
    if (file == null) {
      return SubcommandImportOutcome(success: false, message: '非法的沙箱文件路径: $savePath');
    }
    await file.parent.create(recursive: true);
    await file.writeAsString(content);
    await AppDatabase.instance.putVar(savePath, content);

    return SubcommandImportOutcome(
      success: true,
      message: '已写入依赖文件「$savePath」(${content.length} 字符)',
    );
  }

  /// 3. 处理海阔视界 @import= 子接口扩展口令（如 聚阅接口、云盘君搜索引擎、壳规则子源等）
  static Future<SubcommandImportOutcome> importRuleInterfaceCommand(
    String text, {
    HikerRule? preferredMother,
    String? ruleFilesDirectory,
  }) async {
    try {
      final importMatch = RegExp(r'^(.*?)@import=\s*(?:(?:\.|\*|#)?js:\s*)?(.*)$', dotAll: true).firstMatch(text);
      if (importMatch == null) {
        return const SubcommandImportOutcome(success: false, message: '未能识别 @import= 接口口令指令');
      }

      final contentPart = AutoImportResultDispatcher.extractEffectiveInput(
        importMatch.group(1)!,
      );
      final importCodeRaw = importMatch.group(2)!.trim();
      final importCode = HikerJsEngine.cleanJsCodePrefix(importCodeRaw);

      final targetRule = extractTargetMotherRule(importCode, contentPart);
      if (targetRule.isEmpty && preferredMother == null) {
        return const SubcommandImportOutcome(success: false, message: '未能从子口令中提取到有效的母体小程序名称');
      }

      final motherRule = await _findMotherRule(targetRule, preferredMother: preferredMother);
      if (motherRule == null) {
        return SubcommandImportOutcome(
          success: false,
          message: '此接口依赖母体小程序「$targetRule」，请先导入「$targetRule」主程序后再导入此子口令',
        );
      }

      final title = _extractInterfaceTitle(contentPart, motherRule.title);

      // 轨道 1: 云盘君简等直通快速入库（同步写入沙箱真实文件系统 + AppDatabase）
      final directOutcome = await _tryDirectCloudListImport(
        motherRule: motherRule,
        contentPart: contentPart,
        title: title,
        ruleFilesDirectory: ruleFilesDirectory,
      );
      if (directOutcome != null) return directOutcome;

      // 轨道 2: 通用母体沙箱执行（走 HikerIsolateRunner 复用纯 Dart 零 curl 同步网络桥）
      final pagePath = _extractTargetPagePath(importCode) ?? 'import';
      final engine = HikerIsolateRunner(
        rule: motherRule,
        ruleFilesDirectory: ruleFilesDirectory,
      );
      List<RuleItem> resultItems = const [];
      List<HikerUiAction> uiActions = const [];
      try {
        await engine.initSandbox(
          currentUrl: 'hiker://page/$pagePath?rule=${Uri.encodeComponent(motherRule.title)}',
          input: contentPart,
          page: 1,
          prefetchUrl: false,
        );

        final importPageRule = await engine.getSubPageRule(pagePath);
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

      // 真实落盘与数据写入守卫：校验是否真正生成了非空规则文件或数据库持久化
      if (motherRule.title.contains('云盘君')) {
        const savePath = 'hiker://files/rules/LoyDgIk/aliSimpleRules.json';
        final sandboxFile = EngineFileSystemBridge.resolveHikerFile(savePath, ruleFilesDirectory: ruleFilesDirectory);
        final varVal = await AppDatabase.instance.getVar('${motherRule.title}@$savePath');
        final fileWritten = sandboxFile != null && await sandboxFile.exists() && (await sandboxFile.length()) > 0;
        final varWritten = varVal != null && varVal.trim().isNotEmpty && varVal.trim() != '[]';
        if (!fileWritten && !varWritten) {
          return SubcommandImportOutcome(
            success: false,
            affectedMother: motherRule,
            message: '导入未生效：未能生成子规则文件（可能因外链已失效或解析异常）',
          );
        }
      }

      EngineFileSystemBridge.invalidateDirCache();
      HikerIsolateWarmPool.instance.invalidateRule(motherRule.title);

      final outcome = AutoImportResultDispatcher.inspectOutcome(
        resultItems: resultItems,
        uiActions: uiActions,
      );
      if (outcome.errorMessage != null) {
        return SubcommandImportOutcome(
          success: false,
          affectedMother: motherRule,
          message: outcome.errorMessage!,
        );
      }

      return SubcommandImportOutcome(
        success: true,
        affectedMother: motherRule,
        message: outcome.toastMessage?.isNotEmpty == true
            ? outcome.toastMessage!
            : '成功导入「$title」到主程序「${motherRule.title}」',
        targetPageUrl: outcome.targetPageUrl,
      );
    } catch (e) {
      debugPrint('[RuleSubcommandImporter] 子接口扩展导入异常: $e');
      return SubcommandImportOutcome(success: false, message: '子接口导入失败: $e');
    }
  }

  /// 从 @import= 代码与内容段中提取母体小程序名称
  static String extractTargetMotherRule(String importCode, String contentPart) {
    // 1. 匹配 ?rule=xxx / &rule=xxx（兼容引号拼接、JSON 转义反斜杠、URL 编码及中文符号）
    final ruleParamMatch = RegExp(
      r'''[?&]rule=(?:['"]\s*\+\s*['"]?)?([^'"\\&;()\r\n]+)''',
    ).firstMatch(importCode);
    if (ruleParamMatch != null && ruleParamMatch.group(1) != null) {
      var raw = ruleParamMatch.group(1)!.trim();
      try {
        raw = Uri.decodeComponent(raw).trim();
      } catch (_) {}
      raw = raw.replaceAll(RegExp(r'''^[\s\\"'`]+|[\s\\"'`]+$'''), '').trim();
      if (raw.isNotEmpty) return raw;
    }

    // 2. 匹配 getRule('xxx') / findRule('xxx')
    final fnMatch = RegExp(r'''(?:getRule|findRule)\(\s*\\?['"]([^'"\\]+)\\?['"]\s*\)''').firstMatch(importCode);
    if (fnMatch != null && fnMatch.group(1)!.trim().isNotEmpty) {
      return fnMatch.group(1)!.trim();
    }

    // 3. 从内容前缀提取「小程序【xxx】」或「xxx接口」
    if (contentPart.isNotEmpty) {
      final bracketMatch = RegExp(r'小程序【([^】]+)】').firstMatch(contentPart);
      if (bracketMatch != null && bracketMatch.group(1)!.trim().isNotEmpty) {
        return bracketMatch.group(1)!.trim();
      }
      final cpMatch = RegExp(
        r'(?:云口令[：:]|母体[：:]|小程序[：:])?([a-zA-Z0-9_\u4e00-\u9fa5\.\·\-]{1,25})接口',
      ).firstMatch(contentPart);
      if (cpMatch != null && cpMatch.group(1)!.trim().isNotEmpty) {
        return cpMatch.group(1)!.trim();
      }
    }
    return '';
  }

  static String? _extractTargetPagePath(String importCode) {
    final m = RegExp(r'''hiker:\/\/page\/([^?'"&\s()]+)''').firstMatch(importCode);
    return m?.group(1)?.trim();
  }

  static String _resolveMotherTitleFromPage(Map<String, dynamic> pageJson, String? motherHint) {
    for (final key in const ['parent', 'ruleTitle', 'rule_title', 'mother', 'from', 'homeTitle', 'ruleName']) {
      final v = pageJson[key]?.toString().trim();
      if (v != null && v.isNotEmpty) return v;
    }
    return motherHint?.trim() ?? '';
  }

  static Future<HikerRule?> _findMotherRule(String targetTitle, {HikerRule? preferredMother}) async {
    final allRules = await AppDatabase.instance.getAllRules();
    if (targetTitle.isNotEmpty) {
      // 优先精确匹配
      for (final r in allRules) {
        if (r.title.trim() == targetTitle) return r;
      }
      // 其次包含匹配
      for (final r in allRules) {
        if (r.title.contains(targetTitle) || targetTitle.contains(r.title)) return r;
      }
    }
    return preferredMother;
  }

  static String _normalizeSandboxFilePath(String rawName, String tag) {
    final clean = rawName.trim().replaceAll('\\', '/');
    if (clean.startsWith('hiker://files/')) return clean;
    if (tag == 'js_url' || clean.endsWith('.js')) {
      final fileName = clean.split('/').where((s) => s.isNotEmpty).last;
      return 'hiker://files/rules/js/$fileName';
    }
    final sanitized = clean.replaceFirst(RegExp(r'^/+'), '');
    return 'hiker://files/rules/$sanitized';
  }

  static String _extractInterfaceTitle(String contentPart, String motherTitle) {
    final countMatch = RegExp(r'(?:共|包含)?(?:[「\[\(（])?(\d+)(?:[」\]\)）])?条').firstMatch(contentPart);
    final countBadge = countMatch != null ? ' (${countMatch.group(1)}条)' : '';
    var candidate = contentPart.split(RegExp(r'[,，;；\s\r\n]+\$'))[0].trim();
    candidate = candidate
        .replaceAll(RegExp(r'\$[a-zA-Z0-9_\u4e00-\u9fa5\.\/]+\$b?'), '')
        .replaceAll(RegExp(r'\$[a-zA-Z0-9+/=_-]{4,}'), '')
        .replaceAll(RegExp(r'https?:\/\/[^\s]+'), '')
        .replaceAll(RegExp(r'复制(?:整条)?口令(?:打开(?:软件|海阔视界|app))?(?:就会|即可)?(?:自动)?导入'), '')
        .replaceAll(RegExp(r'[，,。！!；;\s]+共[「\[\(（]?\d+[」\]\)）]?条'), '')
        .replaceAll(RegExp(r'^[，,。！!；;:\s]+|[，,。！!；;:\s]+$'), '')
        .trim();
    return candidate.isNotEmpty ? '$candidate$countBadge' : '$motherTitle扩展接口';
  }

  static bool _hasExecutableSearchLogic(Map item) {
    final find = item['find']?.toString().trim() ?? '';
    final ruleType = item['ruleType']?.toString().trim().toUpperCase() ?? '';
    return find.isNotEmpty || ruleType == 'JSON' || ruleType == 'HTML';
  }

  static Future<SubcommandImportOutcome?> _tryDirectCloudListImport({
    required HikerRule motherRule,
    required String contentPart,
    required String title,
    String? ruleFilesDirectory,
  }) async {
    if (!contentPart.contains('\$')) return null;
    final passParts = contentPart.split('\$');
    if (passParts.length < 3) return null;
    final type = passParts[2].trim().toLowerCase();
    if (type != 'a' && type != 'b') return null;

    final rawSegment = passParts[1].trim();
    final rawB64 = type == 'a'
        ? rawSegment
        : await RuleCloudPasteResolver.fetchCloudPasteRaw(rawSegment);
    if (rawB64.isEmpty) return null;

    final decodedStr = RuleCloudPasteResolver.safeDecodeBase64(rawB64);
    if (decodedStr == null || decodedStr.isEmpty) return null;

    try {
      final decodedRaw = jsonDecode(decodedStr);
      final List<dynamic> decodedJson = decodedRaw is List
          ? decodedRaw
          : (decodedRaw is Map ? [decodedRaw] : const []);
      if (decodedJson.isEmpty) return null;

      final executableIncoming = decodedJson
          .whereType<Map>()
          .where(_hasExecutableSearchLogic)
          .toList();
      if (executableIncoming.isEmpty) {
        return SubcommandImportOutcome(
          success: false,
          affectedMother: motherRule,
          message: '导入失败：子规则载荷为空壳（缺少可执行 find/ruleType 搜索逻辑），请更新规则仓库源后重试',
        );
      }

      const savePath = 'hiker://files/rules/LoyDgIk/aliSimpleRules.json';
      List<dynamic> existingRules = [];

      // 优先读取真实沙箱文件，其次兜底数据库变量
      final sandboxFile = EngineFileSystemBridge.resolveHikerFile(savePath, ruleFilesDirectory: ruleFilesDirectory);
      String? existingStr;
      if (sandboxFile != null && await sandboxFile.exists()) {
        existingStr = await sandboxFile.readAsString();
      }
      existingStr ??= await AppDatabase.instance.getVar('${motherRule.title}@$savePath');

      if (existingStr != null && existingStr.isNotEmpty) {
        try {
          final parsedExisting = jsonDecode(existingStr);
          if (parsedExisting is List) existingRules = parsedExisting;
        } catch (_) {}
      }

      int newCount = 0;
      for (final item in executableIncoming) {
        final incomingMap = Map<String, dynamic>.from(item);
        final idx = existingRules.indexWhere((e) => e is Map && e['name'] == incomingMap['name']);
        if (idx >= 0) {
          final merged = Map<String, dynamic>.from(existingRules[idx] as Map);
          for (final entry in incomingMap.entries) {
            if (entry.value != null && entry.value.toString().isNotEmpty) {
              merged[entry.key] = entry.value;
            }
          }
          existingRules[idx] = merged;
        } else {
          newCount++;
          existingRules.add(incomingMap);
        }
      }

      final newContent = jsonEncode(existingRules);
      // 双写闭环：同步写入真实沙箱文件系统 + AppDatabase，并失效目录缓存与温热 Isolate
      if (sandboxFile != null) {
        await sandboxFile.parent.create(recursive: true);
        await sandboxFile.writeAsString(newContent);
      }
      await AppDatabase.instance.putVar('${motherRule.title}@$savePath', newContent);
      await AppDatabase.instance.putVar('${motherRule.title}@aliSimpleRules', newContent);
      EngineFileSystemBridge.invalidateDirCache();
      HikerIsolateWarmPool.instance.invalidateRule(motherRule.title);

      return SubcommandImportOutcome(
        success: true,
        affectedMother: motherRule,
        message: '成功导入「$title」到主程序「${motherRule.title}」！新增：$newCount，覆盖更新：${executableIncoming.length - newCount}',
      );
    } catch (e) {
      debugPrint('[RuleSubcommandImporter] 直通入库解析异常: $e');
      return null;
    }
  }
}
