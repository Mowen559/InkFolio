import 'dart:convert';
import 'package:flutter_js/flutter_js.dart';
import '../../../domain/models/hiker_rule_export_serializer.dart';
import '../../../domain/models/rule.dart';
import '../../database/app_database.dart';
import '../../database/rule_dao.dart';
import '../../network/hiker_virtual_protocol_resolver.dart';
import '../builtin_meta_templates.dart';
import 'engine_filesystem_bridge.dart';
import 'js_code_sanitizer.dart';

/// 跨规则与元模板查找桥接器
///
/// 专职负责小程序之间的 `$.require` 跨模块引用、模板继承与 `hiker://` 自定义协议解析。
class EngineRuleLookupBridge {
  EngineRuleLookupBridge._();

  /// 从规则的 pages JSON 中查找指定 path 的代码
  static String findPageCodeFromJson(String? pagesJson, String pagePath) {
    if (pagesJson == null || pagesJson.isEmpty) return '';
    try {
      final list = jsonDecode(pagesJson);
      if (list is List) {
        for (final p in list) {
          if (p is Map &&
              (p['path'] == pagePath || p['name'] == pagePath || p['title'] == pagePath)) {
            return p['rule']?.toString() ?? '';
          }
        }
      }
    } catch (_) {}
    return '';
  }

  /// 从规则的 pages JSON 中查找指定 path 的完整 Page 字典对象
  static Map<String, dynamic>? findPageFromJson(String? pagesJson, String pagePath) {
    if (pagesJson == null || pagesJson.isEmpty) return null;
    try {
      final list = jsonDecode(pagesJson);
      if (list is List) {
        for (final p in list) {
          if (p is Map &&
              (p['path'] == pagePath || p['name'] == pagePath || p['title'] == pagePath)) {
            return Map<String, dynamic>.from(p);
          }
        }
      }
    } catch (_) {}
    return null;
  }

  /// 同步解析 `hiker://` / `rule://` 协议资源（微页面、本地文件、规则与同步回退）
  static String? resolveHikerProtocolSync(
    String rawUrl, {
    required HikerRule currentRule,
    required List<Map<String, String>> parsedPageList,
    required String? ruleFilesDirectory,
    bool toHex = false,
    bool allowAsyncDataFallback = false,
  }) {
    final trimmed = rawUrl.trim();
    if (!trimmed.startsWith('hiker://') && !trimmed.startsWith('rule://') && !trimmed.startsWith('file://')) {
      return null;
    }
    if (trimmed == 'hiker://empty' || trimmed.startsWith('hiker://empty?') || trimmed.startsWith('hiker://empty#')) {
      return '';
    }
    if (allowAsyncDataFallback) {
      if (trimmed == 'hiker://home' || trimmed.startsWith('hiker://home?') || trimmed.startsWith('hiker://home#')) {
        final cachedRules = RuleDao.loadedRulesSnapshot;
        if (cachedRules != null) {
          return jsonEncode(cachedRules.map(HikerRuleExportSerializer.sanitize).toList());
        }
        return jsonEncode([HikerRuleExportSerializer.sanitize(currentRule)]);
      }
      if (trimmed.startsWith('hiker://home@') || trimmed.startsWith('rule://')) {
        final prefixLen = trimmed.startsWith('rule://') ? 7 : 13;
        final name = Uri.decodeComponent(trimmed.substring(prefixLen).split('?')[0].split('#')[0]).trim();
        if (name.isEmpty) return '';
        if (name == currentRule.title) return HikerRuleExportSerializer.encode(currentRule);
        final cached = AppDatabase.getCachedRuleByTitle(name) ?? BuiltinMetaTemplateRegistry.instance.findTemplate(name);
        return cached != null ? HikerRuleExportSerializer.encode(cached) : '';
      }
      if (trimmed.startsWith('hiker://history') ||
          trimmed.startsWith('hiker://collection') ||
          trimmed.startsWith('hiker://download') ||
          trimmed.startsWith('hiker://bookmark')) {
        return '[]';
      }
    }

    if (rawUrl.startsWith('hiker://page/')) {
      final pagePart = rawUrl.substring('hiker://page/'.length);
      final qIdx = pagePart.indexOf('?');
      final cleanPath = (qIdx != -1 ? pagePart.substring(0, qIdx) : pagePart).split('#')[0].trim();
      String? targetRuleTitle;
      if (qIdx != -1) {
        final pairs = pagePart.substring(qIdx + 1).split('&');
        for (final pair in pairs) {
          final kv = pair.split('=');
          if (kv.length >= 2 && kv[0] == 'rule') {
            targetRuleTitle = Uri.decodeComponent(kv.sublist(1).join('='));
          }
        }
      }

      if (targetRuleTitle == null || targetRuleTitle.isEmpty || targetRuleTitle == currentRule.title) {
        final pageObj = parsedPageList.firstWhere(
          (p) => p['path'] == cleanPath || p['name'] == cleanPath,
          orElse: () => {},
        );
        if (pageObj.isNotEmpty) return jsonEncode(pageObj);
      }

      final effectiveRule = (targetRuleTitle != null && targetRuleTitle.isNotEmpty)
          ? targetRuleTitle
          : (currentRule.title.isNotEmpty ? currentRule.title : '模板·Q');

      // 1. 优先从内存元模板注册表快速检索
      final metaObj = BuiltinMetaTemplateRegistry.instance.findPageObject(effectiveRule, cleanPath);
      if (metaObj != null) return jsonEncode(metaObj);

      // 2. 检索已安装的规则缓存
      final installed = AppDatabase.getCachedRuleByTitle(effectiveRule);
      if (installed != null) {
        final pageObj = findPageFromJson(installed.pages, cleanPath);
        if (pageObj != null) return jsonEncode(pageObj);
      }

      // 3. 缺省回落到模板·Q
      if (effectiveRule != '模板·Q') {
        final fallbackObj = BuiltinMetaTemplateRegistry.instance.findPageObject('模板·Q', cleanPath);
        if (fallbackObj != null) return jsonEncode(fallbackObj);
        final fallbackRule = AppDatabase.getCachedRuleByTitle('模板·Q');
        if (fallbackRule != null) {
          final pageObj = findPageFromJson(fallbackRule.pages, cleanPath);
          if (pageObj != null) return jsonEncode(pageObj);
        }
      }
      return '';
    }

    if (rawUrl.startsWith('hiker://assets/')) {
      final assetName = rawUrl.substring(15).split('?')[0].split('#')[0];
      if (assetName.startsWith('translate/')) {
        final localFile = EngineFileSystemBridge.resolveHikerFile(assetName);
        if (localFile != null && localFile.existsSync()) {
          try {
            return localFile.readAsStringSync();
          } catch (_) {}
        }
        return allowAsyncDataFallback ? '' : null;
      }
      final syncAsset = HikerVirtualProtocolResolver.resolveBuiltinAssetSync(
        assetName,
        fallbackToStub: allowAsyncDataFallback,
      );
      if (syncAsset != null) return syncAsset;
      return allowAsyncDataFallback ? '' : null;
    }

    if (rawUrl.startsWith('hiker://files/') || rawUrl.startsWith('file://')) {
      final target = EngineFileSystemBridge.resolveReadableHikerFile(
        rawUrl,
        ruleFilesDirectory: ruleFilesDirectory,
      );
      if (target != null && target.existsSync()) {
        try {
          if (toHex) {
            return target.readAsBytesSync().map((b) => b.toRadixString(16).padLeft(2, '0')).join();
          }
          return target.readAsStringSync();
        } catch (_) {}
      }
      return '';
    }

    return null;
  }

  /// 注册跨规则/模板 Native 查找通道
  static void registerChannels(
    JavascriptRuntime jsRuntime, {
    required HikerRule currentRule,
    required HikerRule? Function(String title)? findInstalledRule,
    required bool Function() isDisposed,
  }) {
    jsRuntime.onMessage('__native_getRuleByTitle', (dynamic args) {
      if (isDisposed()) return '';
      final queryTitle = args?.toString().trim() ?? '';
      if (queryTitle.isEmpty) return '';
      if (queryTitle == currentRule.title) {
        return HikerRuleExportSerializer.encode(currentRule);
      }
      final cached = findInstalledRule?.call(queryTitle) ?? AppDatabase.getCachedRuleByTitle(queryTitle);
      if (cached != null) {
        return HikerRuleExportSerializer.encode(cached);
      }
      final builtin = BuiltinMetaTemplateRegistry.instance.findTemplate(queryTitle);
      if (builtin != null) {
        return HikerRuleExportSerializer.encode(builtin);
      }
      return '';
    });

    jsRuntime.onMessage('__native_getPageByRuleAndPath', (dynamic args) {
      if (isDisposed()) return '';
      final map = JsCodeSanitizer.safeMap(args);
      if (map == null) return '';
      final ruleTitle = map['rule']?.toString().trim() ?? '';
      final pagePath = map['path']?.toString().trim() ?? '';
      if (pagePath.isEmpty) return '';

      // hiker://assets/*：注入脚本/内置资产直达（crypto-java.js 等真实现）。
      // 此前该处理器没有资产分支，\$.require('hiker://assets/crypto-java.js') 会落到
      // _createDummyModule()，探针表现为 keys=__isDummyModule,home,search,… 且 Data.parseUTF8 不存在。
      if (pagePath.startsWith('hiker://assets/')) {
        final assetName = pagePath.substring(15).split('?')[0].split('#')[0];
        final assetCode = HikerVirtualProtocolResolver.resolveBuiltinAssetSync(assetName, fallbackToStub: false);
        return (assetCode != null && assetCode.isNotEmpty) ? assetCode : '';
      }

      if (ruleTitle.isEmpty || ruleTitle == currentRule.title) {
        final localCode = findPageCodeFromJson(currentRule.pages, pagePath);
        if (localCode.isNotEmpty) return localCode;
      }

      final effectiveRule = ruleTitle.isNotEmpty ? ruleTitle : '模板·Q';
      if (effectiveRule != currentRule.title) {
        final cached = findInstalledRule?.call(effectiveRule) ?? AppDatabase.getCachedRuleByTitle(effectiveRule);
        if (cached != null) {
          final cachedCode = findPageCodeFromJson(cached.pages, pagePath);
          if (cachedCode.isNotEmpty) return cachedCode;
        }
      }

      final builtinCode = BuiltinMetaTemplateRegistry.instance.findPageCode(effectiveRule, pagePath);
      if (builtinCode != null && builtinCode.isNotEmpty) return builtinCode;

      if (effectiveRule != '模板·Q') {
        final fallbackCode = BuiltinMetaTemplateRegistry.instance.findPageCode('模板·Q', pagePath);
        if (fallbackCode != null && fallbackCode.isNotEmpty) return fallbackCode;
        final fallbackRule = findInstalledRule?.call('模板·Q') ?? AppDatabase.getCachedRuleByTitle('模板·Q');
        if (fallbackRule != null) {
          final code = findPageCodeFromJson(fallbackRule.pages, pagePath);
          if (code.isNotEmpty) return code;
        }
      }
      return '';
    });

    jsRuntime.onMessage('__native_getPageObjectByRuleAndPath', (dynamic args) {
      if (isDisposed()) return '';
      final map = JsCodeSanitizer.safeMap(args);
      if (map == null) return '';
      final ruleTitle = map['rule']?.toString().trim() ?? '';
      final pagePath = map['path']?.toString().trim() ?? '';
      if (pagePath.isEmpty) return '';

      // 1. 本地当前规则
      if (ruleTitle.isEmpty || ruleTitle == currentRule.title) {
        final localPage = findPageFromJson(currentRule.pages, pagePath);
        if (localPage != null) return jsonEncode(localPage);
      }

      // 2. 指定了跨规则名称或有效元模板
      final effectiveRule = ruleTitle.isNotEmpty ? ruleTitle : '模板·Q';
      if (effectiveRule != currentRule.title) {
        final cached = findInstalledRule?.call(effectiveRule) ?? AppDatabase.getCachedRuleByTitle(effectiveRule);
        if (cached != null) {
          final cachedPage = findPageFromJson(cached.pages, pagePath);
          if (cachedPage != null) return jsonEncode(cachedPage);
        }
      }

      // 3. 查内存注册表
      final pageObj = BuiltinMetaTemplateRegistry.instance.findPageObject(effectiveRule, pagePath);
      if (pageObj != null) return jsonEncode(pageObj);

      if (effectiveRule != '模板·Q') {
        final fallbackObj = BuiltinMetaTemplateRegistry.instance.findPageObject('模板·Q', pagePath);
        if (fallbackObj != null) return jsonEncode(fallbackObj);
        final fallbackRule = findInstalledRule?.call('模板·Q') ?? AppDatabase.getCachedRuleByTitle('模板·Q');
        if (fallbackRule != null) {
          final page = findPageFromJson(fallbackRule.pages, pagePath);
          if (page != null) return jsonEncode(page);
        }
      }
      return '';
    });
  }
}
