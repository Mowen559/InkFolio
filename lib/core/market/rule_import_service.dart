import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../network/http_client.dart';
import '../database/app_database.dart';
import '../../domain/models/rule.dart';
import '../engine/js_engine.dart';
import '../engine/sandbox/hiker_crypto_bridge.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';
import 'rule_merge_strategy.dart';

/// 规则导入处理结果
class RuleImportResult {
  final bool success;
  final List<HikerRule> rules;
  final String message;

  RuleImportResult({
    required this.success,
    this.rules = const [],
    required this.message,
  });
}

/// 全局规则更新响应式总线派生类
class RuleChangeNotifier extends ChangeNotifier {
  void notifyRuleChanged() => notifyListeners();
}

/// 海阔视界 (HikerView) 规则口令与云剪贴板全能解析引擎
/// 支持：
/// 1. 云口令：云6oooole / 云60000le (PasteMe)、云5oooole (cmd.im)、云2oooole (NetCut/TextDB)
/// 2. 官方标准分享口令：￥home_rule_v2￥、￥home_rule￥、￥home_rule_url￥ 等
/// 3. Base64 编码规则：base64://@标题@...、rule://...
/// 4. HTTP / HTTPS 规则文件与 API 直链
/// 5. 原始 JSON 规则文本（单条规则或规则合集数组）
class RuleImportService {
  static final RuleImportService instance = RuleImportService._init();
  RuleImportService._init();

  /// 全局规则更新响应式总线（通知主页、搜索页、弹窗联动刷新）
  static final RuleChangeNotifier changeNotifier = RuleChangeNotifier();

  /// 智能嗅探文本是否为可解析的海阔规则口令或云剪切板短口令
  bool isRuleCommand(String rawInput) {
    final text = rawInput.trim();
    if (text.isEmpty || text.length < 5) return false;

    // 1. 云口令 (云6oooole / 云5oooole / 云2oooole / pasteme / cmd.im / netcut)
    if (RegExp(r'(?:https?:\/\/pasteme(?:\.tyrantg\.com|\.cn|\.net)?\/|云6[o0]+le\/)', caseSensitive: false).hasMatch(text) ||
        RegExp(r'(?:https?:\/\/(?:www\.)?cmd\.im\/|云5[o0]+le\/)', caseSensitive: false).hasMatch(text) ||
        RegExp(r'(?:https?:\/\/(?:www\.)?(?:netcut\.cn|textdb\.online)\/|(?:https?:\/\/)?云2[o0]+le\/|apidb\/)', caseSensitive: false).hasMatch(text) ||
        RegExp(r'云[0-9]+[o0]+le\/', caseSensitive: false).hasMatch(text)) {
      return true;
    }

    // 2. 海阔视界标准分享口令 ￥home_rule_v2￥ 等 (兼容全角￥与半角¥及空格)
    if (RegExp(r'[￥¥]\s*[a-zA-Z0-9_]+\s*[￥¥]').hasMatch(text) ||
        text.contains('海阔视界规则分享') ||
        (text.contains('海阔视界') && text.contains('小程序【')) ||
        text.contains('base64://@') ||
        text.startsWith('rule://')) {
      return true;
    }

    // 3. 规则扩展接口 @import=
    if (text.contains('@import=')) {
      return true;
    }

    // 4. 原生 JSON 规则 (单规则或规则集合)
    if ((text.startsWith('{') && text.endsWith('}')) || (text.startsWith('[') && text.endsWith(']'))) {
      if (text.contains('"title"') || text.contains('"find_rule"') || text.contains('"search_find"') || text.contains('"searchFind"')) {
        return true;
      }
    }

    // 5. 规则直链 (以 .json 结尾或含 rule 的 URL)
    if ((text.startsWith('http://') || text.startsWith('https://')) &&
        (text.endsWith('.json') || text.contains('/rule') || text.contains('raw.githubusercontent.com') || text.contains('jsdelivr.net'))) {
      return true;
    }

    return false;
  }

  /// 从口令中提取小程序名称（用于弹窗提示用户）
  String extractRuleTitlePreview(String rawInput) {
    final text = rawInput.trim();
    if (text.isEmpty) return '海阔小程序';

    // A. 匹配「小程序：xxx」
    final mSub = RegExp(r'小程序[：:]\s*([^\r\n]+)').firstMatch(text);
    if (mSub != null) {
      final t = mSub.group(1)!.trim();
      if (t.isNotEmpty) return t;
    }

    // B. 匹配「小程序【xxx】」
    final mBracket = RegExp(r'小程序【([^】]+)】').firstMatch(text);
    if (mBracket != null) {
      final t = mBracket.group(1)!.trim();
      if (t.isNotEmpty) return t;
    }

    // C. 匹配「base64://@xxx@」
    final mB64 = RegExp(r'base64:\/\/@([^@]+)@').firstMatch(text);
    if (mB64 != null) {
      final t = mB64.group(1)!.trim();
      if (t.isNotEmpty) return t;
    }

    // D. 若为 JSON 提取 title
    final mJsonTitle = RegExp(r'"title"\s*:\s*"([^"]+)"').firstMatch(text);
    if (mJsonTitle != null) {
      final t = mJsonTitle.group(1)!.trim();
      if (t.isNotEmpty) return t;
    }

    // E. 兜底提取短口令前缀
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
    if (RegExp(r'[￥¥]\s*home_rule_v2\s*[￥¥]').hasMatch(text)) return '标准小程序 V2';
    if (RegExp(r'[￥¥]\s*home_rule\s*[￥¥]').hasMatch(text)) return '标准小程序';
    if (text.contains('base64://')) return 'Base64 离线口令';
    if (text.contains('@import=')) return '扩展接口口令';
    if (text.startsWith('http://') || text.startsWith('https://')) return '网络直链';
    if (text.startsWith('{') || text.startsWith('[')) return 'JSON 规则';
    return '海阔口令';
  }

  /// 核心入口：解析文本并自动入库
  Future<RuleImportResult> parseAndImport(String rawInput) async {
    final text = rawInput.trim();
    if (text.isEmpty) {
      return RuleImportResult(success: false, message: '输入内容为空');
    }

    // 0. 优先探测规则扩展接口口令 (@import= 钩子，例如 聚阅接口、云盘君搜索引擎等)
    if (text.contains('@import=')) {
      final res = await _handleRuleInterfaceImport(text);
      if (res.success && res.rules.isNotEmpty) {
        await AppDatabase.instance.setActiveRuleId(res.rules.first.id);
      }
      return res;
    }

    try {
      final List<HikerRule> parsedRules = await resolveRulesFromText(text);
      if (parsedRules.isEmpty) {
        return RuleImportResult(success: false, message: '未能识别出有效的海阔小程序规则');
      }

      // 批量持久化入库（执行非破坏性增量合流，保全本地分组与用户定制）
      final mergedRules = <HikerRule>[];
      for (final rule in parsedRules) {
        final existing = await AppDatabase.instance.getRuleByTitle(rule.title);
        final effectiveRule = RuleMergeStrategy.merge(incoming: rule, existing: existing);
        await AppDatabase.instance.insertOrUpdateRule(effectiveRule);
        mergedRules.add(effectiveRule);
      }

      // 导入成功后自动将新导入的小程序置为当前活跃规则，实现无缝即时切换
      if (mergedRules.isNotEmpty) {
        await AppDatabase.instance.setActiveRuleId(mergedRules.first.id);
      }

      // 通知全局监听者（例如 HomePage 顶栏与规则列表）实时响应
      changeNotifier.notifyRuleChanged();

      if (parsedRules.length == 1) {
        return RuleImportResult(
          success: true,
          rules: parsedRules,
          message: '成功导入小程序: ${parsedRules.first.title}',
        );
      } else {
        return RuleImportResult(
          success: true,
          rules: parsedRules,
          message: '成功批量导入 ${parsedRules.length} 个小程序规则',
        );
      }
    } catch (e) {
      debugPrint('[RuleImportService] 解析导入异常: $e');
      return RuleImportResult(
        success: false,
        message: '规则导入失败: $e',
      );
    }
  }

  /// 递归多层解包，最终提纯出 HikerRule 列表
  Future<List<HikerRule>> resolveRulesFromText(String input, {int depth = 0}) async {
    if (depth > 6) {
      throw Exception('口令递归解包层级超过限制');
    }

    String current = input.trim();
    // 移除 UTF-8 BOM
    if (current.startsWith('\uFEFF')) {
      current = current.substring(1).trim();
    }

    // 1. 尝试直接解析为 JSON
    final directRules = _tryParseJsonToRules(current);
    if (directRules != null && directRules.isNotEmpty) {
      return directRules;
    }

    // 2. 探测云口令：云6oooole / 云60000le / PasteMe
    final pasteMeMatch = RegExp(
      r'(?:https?:\/\/pasteme(?:\.tyrantg\.com|\.cn|\.net)?\/|云6[o0]+le\/)([a-zA-Z0-9_\-\/@]+)',
      caseSensitive: false,
    ).firstMatch(current);

    if (pasteMeMatch != null) {
      final pathPart = pasteMeMatch.group(1)!;
      final segments = pathPart.split('/').where((s) => s.isNotEmpty).toList();
      final codeParamWithAt = segments.isNotEmpty ? segments.last : pathPart;
      
      // 提取 codeId 与可选密码
      String codeId = codeParamWithAt.split('@').first;
      String codeParam = codeParamWithAt;
      if (!codeParamWithAt.contains('@') && segments.length >= 2) {
        final pwd = segments[segments.length - 2];
        if (pwd != 'xxxxxx' && pwd != 'pasteme.tyrantg.com') {
          codeParam = '$codeId@$pwd';
        }
      }

      final apiUrl = 'https://pasteme.tyrantg.com/api/getContent/$codeParam';
      debugPrint('[RuleImportService] 请求 PasteMe 云剪贴板: $apiUrl');
      final resp = await AppHttpClient.instance.fetchText(apiUrl, timeoutMs: 12000);
      if (resp.isNotEmpty) {
        try {
          final json = jsonDecode(resp);
          if (json is Map && json['data'] != null) {
            final cloudData = json['data'].toString();
            return await resolveRulesFromText(cloudData, depth: depth + 1);
          }
        } catch (_) {}
      }
      throw Exception('无法从 PasteMe 云剪贴板获取有效规则内容');
    }

    // 3. 探测云口令：云5oooole / cmd.im
    final cmdImMatch = RegExp(
      r'(?:https?:\/\/(?:www\.)?cmd\.im\/|云5[o0]+le\/)([a-zA-Z0-9_\-\/]+)',
      caseSensitive: false,
    ).firstMatch(current);

    if (cmdImMatch != null) {
      final pathPart = cmdImMatch.group(1)!;
      final segments = pathPart.split('/').where((s) => s.isNotEmpty).toList();
      final codeId = segments.isNotEmpty ? segments.last : pathPart;
      final apiUrl = 'https://cmd.im/$codeId';
      debugPrint('[RuleImportService] 请求 cmd.im 云剪贴板: $apiUrl');
      final resp = await AppHttpClient.instance.fetchText(apiUrl, timeoutMs: 12000);
      if (resp.isNotEmpty) {
        // 尝试从网页中提取 test_box / pre / code 标签或直接解包
        final boxMatch = RegExp(r'<(?:div|pre)[^>]*class=["\x27]test_box["\x27][^>]*>([\s\S]*?)<\/(?:div|pre)>', caseSensitive: false).firstMatch(resp) ??
                         RegExp(r'<pre[^>]*>([\s\S]*?)<\/pre>', caseSensitive: false).firstMatch(resp);
        final rawContent = boxMatch != null ? boxMatch.group(1)! : resp;
        return await resolveRulesFromText(rawContent.trim(), depth: depth + 1);
      }
      throw Exception('无法从 cmd.im 获取有效规则内容');
    }

    // 4. 探测云口令：云2oooole / NetCut / TextDB
    final netCutMatch = RegExp(
      r'(?:https?:\/\/(?:www\.)?(?:netcut\.cn|textdb\.online)\/|(?:https?:\/\/)?云2[o0]+le\/(?:apidb\/)?|apidb\/)([a-zA-Z0-9_\-]+)',
      caseSensitive: false,
    ).firstMatch(current);

    if (netCutMatch != null) {
      final codeId = netCutMatch.group(1)!;
      final apiUrl = 'https://netcut.cn/api/note/data/?note_id=$codeId';
      debugPrint('[RuleImportService] 请求 NetCut 云剪贴板: $apiUrl');
      final resp = await AppHttpClient.instance.fetchText(apiUrl, timeoutMs: 12000);
      if (resp.isNotEmpty) {
        try {
          final json = jsonDecode(resp);
          if (json is Map && json['data'] != null && json['data']['note_content'] != null) {
            final cloudData = json['data']['note_content'].toString();
            return await resolveRulesFromText(cloudData, depth: depth + 1);
          }
        } catch (_) {}
      }
      throw Exception('无法从 NetCut 云剪贴板获取有效规则内容');
    }

    // 5. 探测 ￥/¥ 分享口令（如 ￥home_rule_v2￥、¥home_rule_v2 ¥ 等）
    final hikerTokenMatch = RegExp(r'[￥¥]\s*([a-zA-Z0-9_]+)\s*[￥¥]\s*([\s\S]+)').firstMatch(current);
    if (hikerTokenMatch != null) {
      final tag = hikerTokenMatch.group(1)!.trim();
      final payload = hikerTokenMatch.group(2)!.trim();

      if (tag == 'home_rule_url') {
        // URL 直链模式
        debugPrint('[RuleImportService] 提取到 home_rule_url: $payload');
        final resp = await AppHttpClient.instance.fetchText(payload, timeoutMs: 15000);
        if (resp.isNotEmpty) {
          return await resolveRulesFromText(resp, depth: depth + 1);
        }
        throw Exception('未能从规则直链下载到有效规则内容: $payload');
      }

      // 其他 home_rule / home_rule_v2 等直接继续向下解包 payload
      return await resolveRulesFromText(payload, depth: depth + 1);
    }

    // 6. 探测 Base64 编码规则：base64://@标题@... 或 rule://...
    final b64Match = RegExp(
      r'(?:base64:\/\/|rule:\/\/)(?:@[^@]+@)?([a-zA-Z0-9+/=_\-\r\n\s]+)',
      caseSensitive: false,
    ).firstMatch(current);

    if (b64Match != null) {
      final rawB64 = b64Match.group(1)!.replaceAll(RegExp(r'\s+'), '');
      // 清洗结尾可能存在的非 Base64 字符
      final b64Clean = rawB64.replaceAll(RegExp(r'[^a-zA-Z0-9+/=_\-]'), '');
      final decodedText = _safeDecodeBase64(b64Clean);
      if (decodedText != null && decodedText.isNotEmpty) {
        return await resolveRulesFromText(decodedText, depth: depth + 1);
      }
    }

    // 7. 探测纯 HTTP/HTTPS 直链
    if (current.startsWith('http://') || current.startsWith('https://')) {
      final urlMatch = RegExp(r'''(https?:\/\/[^\s"'<>]+)''').firstMatch(current);
      if (urlMatch != null) {
        final url = urlMatch.group(1)!;
        debugPrint('[RuleImportService] 尝试请求 HTTP 规则直链: $url');
        final resp = await AppHttpClient.instance.fetchText(url, timeoutMs: 15000);
        if (resp.isNotEmpty) {
          return await resolveRulesFromText(resp, depth: depth + 1);
        }
      }
    }

    // 8. 探测内嵌 JSON（可能文本前后有其他说明文字）
    final jsonSubMatch = RegExp(r'(\{|\[)[\s\S]*(\}|\])').firstMatch(current);
    if (jsonSubMatch != null) {
      final subJson = jsonSubMatch.group(0)!;
      final rules = _tryParseJsonToRules(subJson);
      if (rules != null && rules.isNotEmpty) {
        return rules;
      }
    }

    // 9. 纯 Base64 文本探测（无 base64:// 前缀）
    if (current.length > 30 && RegExp(r'^[a-zA-Z0-9+/=_\-\r\n\s]+$').hasMatch(current)) {
      final b64Clean = current.replaceAll(RegExp(r'\s+'), '');
      final decoded = _safeDecodeBase64(b64Clean);
      if (decoded != null && decoded.isNotEmpty) {
        final rules = _tryParseJsonToRules(decoded);
        if (rules != null && rules.isNotEmpty) {
          return rules;
        }
      }
    }

    throw Exception('未能识别该口令或规则格式');
  }

  /// 尝试将一段纯字符串解析为 HikerRule 规则列表
  List<HikerRule>? _tryParseJsonToRules(String jsonStr) {
    try {
      final dynamic decoded = jsonDecode(jsonStr);

      // Case A: 顶层为 Map
      if (decoded is Map<String, dynamic>) {
        // 是否包含包装合集如 { "rules": [...] } 或 { "data": [...] }
        if (decoded['rules'] is List) {
          return _parseRuleList(decoded['rules'] as List);
        }
        if (decoded['data'] is List) {
          return _parseRuleList(decoded['data'] as List);
        }
        if (decoded['rule'] is Map<String, dynamic>) {
          return [HikerRule.fromJson(decoded['rule'] as Map<String, dynamic>)];
        }

        // 单规则特征探测
        if (decoded.containsKey('title') ||
            decoded.containsKey('rule_name') ||
            decoded.containsKey('name') ||
            decoded.containsKey('find_rule') ||
            decoded.containsKey('url')) {
          return [HikerRule.fromJson(decoded)];
        }
      }

      // Case B: 顶层为 List (合集包)
      if (decoded is List) {
        return _parseRuleList(decoded);
      }
    } catch (_) {
      // 非 JSON 格式，忽略
    }
    return null;
  }

  /// 遍历解析规则列表，过滤掉非法元素
  List<HikerRule> _parseRuleList(List<dynamic> list) {
    final List<HikerRule> rules = [];
    for (final item in list) {
      if (item is Map<String, dynamic>) {
        try {
          rules.add(HikerRule.fromJson(item));
        } catch (e) {
          debugPrint('[RuleImportService] 单条规则转换失败跳过: $e');
        }
      }
    }
    return rules;
  }

  /// 安全 Base64 解码（支持 URL Safe 变体与填充对齐）
  String? _safeDecodeBase64(String input) {
    try {
      String normalized = input.replaceAll('-', '+').replaceAll('_', '/');
      while (normalized.length % 4 != 0) {
        normalized += '=';
      }
      final bytes = base64Decode(normalized);
      return utf8.decode(bytes);
    } catch (e) {
      try {
        // 二次尝试 latin1 兜底
        String normalized = input.replaceAll('-', '+').replaceAll('_', '/');
        while (normalized.length % 4 != 0) {
          normalized += '=';
        }
        return latin1.decode(base64Decode(normalized));
      } catch (_) {
        return null;
      }
    }
  }

  /// 处理海阔视界子接口扩展口令（@import= 钩子，例如 聚阅接口、云盘君搜索引擎等）
  Future<RuleImportResult> _handleRuleInterfaceImport(String text) async {
    try {
      final importMatch = RegExp(r'^(.*?)@import=\s*(?:(?:\.|\*|#)?js:\s*)?(.*)$', dotAll: true).firstMatch(text);
      if (importMatch == null) {
        return RuleImportResult(success: false, message: '未能识别 @import= 接口口令指令');
      }

      final contentPart = importMatch.group(1)!.trim();
      final importCodeRaw = importMatch.group(2)!.trim();
      final importCode = HikerJsEngine.cleanJsCodePrefix(importCodeRaw);

      // 1. 精准提取母体小程序名称
      String targetRule = '';
      final ruleMatch = RegExp(r'''[?&]rule=(?:['"]\s*\+\s*['"]?|['"]?)([^'"&;\s()]+)['"]?''').firstMatch(importCode);
      if (ruleMatch != null && ruleMatch.group(1) != null) {
        try {
          targetRule = Uri.decodeComponent(ruleMatch.group(1)!.trim());
        } catch (_) {
          targetRule = ruleMatch.group(1)!.trim();
        }
      }
      if (targetRule.isEmpty && contentPart.isNotEmpty) {
        final cpMatch = RegExp(r'(?:云口令[：:]|母体[：:]|小程序[：:])?([a-zA-Z0-9_\u4e00-\u9fa5\.\·]{1,25})接口').firstMatch(contentPart);
        if (cpMatch != null) {
          targetRule = cpMatch.group(1)!.trim();
        }
      }

      if (targetRule.isEmpty) {
        return RuleImportResult(success: false, message: '未能从口令中提取到有效的母体小程序名称');
      }

      // 2. 提取人类可读的子源标题与条数
      String title = '$targetRule扩展接口';
      final countMatch = RegExp(r'(?:共|包含)?(?:[「\[\(（])?(\d+)(?:[」\]\)）])?条').firstMatch(contentPart);
      final countBadge = countMatch != null ? ' (${countMatch.group(1)}条)' : '';
      String titleCandidate = contentPart.split(RegExp(r'[,，;；\s\r\n]+\$'))[0].trim();
      titleCandidate = titleCandidate
          .replaceAll(RegExp(r'\$[a-zA-Z0-9_\u4e00-\u9fa5\.\/]+\$b?'), '')
          .replaceAll(RegExp(r'\$[a-zA-Z0-9+/=_-]{4,}'), '')
          .replaceAll(RegExp(r'https?:\/\/[^\s]+'), '')
          .replaceAll(RegExp(r'复制(?:整条)?口令(?:打开(?:软件|海阔视界|app))?(?:就会|即可)?(?:自动)?导入'), '')
          .replaceAll(RegExp(r'[，,。！!；;\s]+共[「\[\(（]?\d+[」\]\)）]?条'), '')
          .replaceAll(RegExp(r'^[，,。！!；;:\s]+|[，,。！!；;:\s]+$'), '')
          .trim();
      if (titleCandidate.isNotEmpty) {
        title = titleCandidate + countBadge;
      }

      // 3. 校验母体小程序是否存在（精准全字匹配优先，防止把历史残留的「聚阅 · xxx」子源误判为母体）
      final allRules = await AppDatabase.instance.getAllRules();
      HikerRule? motherRule;
      for (final r in allRules) {
        if (r.title == targetRule) {
          motherRule = r;
          break;
        }
      }
      if (motherRule == null) {
        for (final r in allRules) {
          if (r.title.contains(targetRule) || targetRule.contains(r.title)) {
            motherRule = r;
            break;
          }
        }
      }

      if (motherRule == null) {
        return RuleImportResult(
          success: false,
          message: '此接口依赖母体小程序「$targetRule」，请先在规则管理中导入「$targetRule」单体小程序后再导入此接口。',
        );
      }

      // 4. 执行母体入库逻辑 (双轨机制：云盘君简专属直通快速入库 + 通用母体沙箱执行)
      bool handledDirect = false;
      String directMessage = '';

      if (contentPart.contains('\$') && contentPart.contains('b')) {
        final passParts = contentPart.split('\$');
        if (passParts.length >= 3) {
          final cloudUrl = passParts[1].trim();
          final type = passParts[2].trim();
          if (type == 'b') {
            final rawB64 = await _fetchCloudPasteRaw(cloudUrl);
            if (rawB64.isNotEmpty) {
              final decodedStr = _safeDecodeBase64(rawB64);
              if (decodedStr != null && decodedStr.isNotEmpty) {
                try {
                  final decodedJson = jsonDecode(decodedStr);
                  if (decodedJson is List) {
                    const savePath = 'hiker://files/rules/LoyDgIk/aliSimpleRules.json';
                    List<dynamic> existingRules = [];
                    final existingStr = await AppDatabase.instance.getVar('${motherRule.title}@$savePath');
                    if (existingStr != null && existingStr.isNotEmpty) {
                      try {
                        final parsedExisting = jsonDecode(existingStr);
                        if (parsedExisting is List) existingRules = parsedExisting;
                      } catch (_) {}
                    }

                    int newCount = 0;
                    for (final item in decodedJson) {
                      if (item is Map) {
                        final idx = existingRules.indexWhere((e) => e is Map && e['name'] == item['name']);
                        if (idx >= 0) {
                          existingRules[idx] = Map<String, dynamic>.from(existingRules[idx])..addAll(Map<String, dynamic>.from(item));
                        } else {
                          newCount++;
                          existingRules.add(item);
                        }
                      }
                    }

                    final newContent = jsonEncode(existingRules);
                    await AppDatabase.instance.putVar('${motherRule.title}@$savePath', newContent);
                    await AppDatabase.instance.putVar('${motherRule.title}@aliSimpleRules', newContent);

                    handledDirect = true;
                    directMessage = '成功导入「$title」到母体「${motherRule.title}」！新增：$newCount，覆盖更新：${decodedJson.length - newCount}';
                  }
                } catch (e) {
                  debugPrint('[RuleImportService] 云盘君简直通入库解析异常: $e');
                }
              }
            }
          }
        }
      }

      // 4.2 聚阅子接口专属直通入库 (对齐 PC 端台账 #123)
      if (!handledDirect && (contentPart.contains('￥') || contentPart.contains('聚阅接口') || motherRule.title.contains('聚阅'))) {
        final juyueRes = await _importJuyueInterfaceDirect(
          text: text,
          contentPart: contentPart,
          motherRule: motherRule,
          title: title,
        );
        if (juyueRes != null && juyueRes.success) {
          changeNotifier.notifyRuleChanged();
          return juyueRes;
        }
      }

      if (!handledDirect) {
        final engine = HikerJsEngine(rule: motherRule);
        await engine.initSandbox(
          currentUrl: 'hiker://page/import?rule=${Uri.encodeComponent(motherRule.title)}',
          input: contentPart,
          page: 1,
        );

        String execCode = '';
        final importPageRule = engine.getSubPageRule('import');
        if (importPageRule != null && importPageRule.isNotEmpty) {
          final safePass = jsonEncode(contentPart);
          execCode = 'js:(function() { var fn = (function() { $importPageRule\n; return \$.exports; })(); if (typeof fn === "function") { return fn($safePass); } })();';
        } else if (importCode.isNotEmpty) {
          execCode = 'js:$importCode';
        }

        if (execCode.isNotEmpty) {
          await engine.executeCode(execCode);
        }
        directMessage = '成功导入「$title」到母体小程序「${motherRule.title}」';
      }

      // 通知全局刷新
      changeNotifier.notifyRuleChanged();

      return RuleImportResult(
        success: true,
        rules: [motherRule],
        message: directMessage,
      );
    } catch (e) {
      debugPrint('[RuleImportService] 子接口扩展导入异常: $e');
      return RuleImportResult(
        success: false,
        message: '接口导入失败: $e',
      );
    }
  }

  /// 提取云剪贴板原始 Base64 文本 (不预先解包)
  Future<String> _fetchCloudPasteRaw(String input) async {
    final text = input.trim();
    // 1. cmd.im (云5oooole)
    final m5 = RegExp(r'(?:https?:\/\/(?:www\.)?cmd\.im\/|云5[o0]+le\/)([a-zA-Z0-9_\-\/]+)', caseSensitive: false).firstMatch(text);
    if (m5 != null) {
      final codeId = m5.group(1)!.split('/').where((s) => s.isNotEmpty).last;
      final html = await AppHttpClient.instance.fetchText('https://cmd.im/$codeId', timeoutMs: 12000);
      if (html.isNotEmpty) {
        final boxMatch = RegExp(r'<(?:div|pre)[^>]*class=["\x27]test_box["\x27][^>]*>([\s\S]*?)<\/(?:div|pre)>', caseSensitive: false).firstMatch(html) ??
                         RegExp(r'<pre[^>]*>([\s\S]*?)<\/pre>', caseSensitive: false).firstMatch(html);
        return (boxMatch != null ? boxMatch.group(1)! : html).trim();
      }
    }

    // 2. PasteMe (云6oooole)
    final m6 = RegExp(r'(?:https?:\/\/pasteme(?:\.tyrantg\.com|\.cn|\.net)?\/|云6[o0]+le\/)([a-zA-Z0-9_\-\/@]+)', caseSensitive: false).firstMatch(text);
    if (m6 != null) {
      final codeParam = m6.group(1)!.split('/').where((s) => s.isNotEmpty).last;
      final resp = await AppHttpClient.instance.fetchText('https://pasteme.tyrantg.com/api/getContent/$codeParam', timeoutMs: 12000);
      if (resp.isNotEmpty) {
        try {
          final j = jsonDecode(resp);
          if (j is Map && j['data'] != null) {
            return j['data'].toString().trim();
          }
        } catch (_) {}
      }
    }

    // 3. NetCut / TextDB (云2oooole)
    final m2 = RegExp(r'(?:https?:\/\/(?:www\.)?(?:netcut\.cn|textdb\.online)\/|(?:https?:\/\/)?云2[o0]+le\/(?:apidb\/)?|apidb\/)([a-zA-Z0-9_\-]+)', caseSensitive: false).firstMatch(text);
    if (m2 != null) {
      final codeId = m2.group(1)!;
      final tdb = await AppHttpClient.instance.fetchText('https://textdb.online/$codeId', timeoutMs: 12000);
      if (tdb.length > 5) return tdb.trim();
      final netcut = await AppHttpClient.instance.fetchText('https://netcut.cn/api/note/data/?note_id=$codeId', timeoutMs: 12000);
      if (netcut.isNotEmpty) {
        try {
          final j = jsonDecode(netcut);
          if (j is Map && j['data'] != null && j['data']['note_content'] != null) {
            return j['data']['note_content'].toString().trim();
          }
        } catch (_) {}
      }
    }

    return text;
  }

  /// 聚阅子接口专属直通入库 (对齐 PC 端台账 #123)
  Future<RuleImportResult?> _importJuyueInterfaceDirect({
    required String text,
    required String contentPart,
    required HikerRule motherRule,
    required String title,
  }) async {
    try {
      // 1. 提取密文 (兼容全角￥与半角¥)
      final parts = contentPart.split(RegExp(r'[￥¥]')).map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
      String cipherPart = '';
      for (final part in parts) {
        if (part == '聚阅接口' || part == '聚阅' || part.length < 10) continue;
        final plain = HikerCryptoBridge.hikerAesDecode('Juyue', part);
        if (plain.isNotEmpty && (plain.startsWith('http') || plain.contains('云') || plain.startsWith('[') || plain.startsWith('{'))) {
          cipherPart = plain;
          break;
        }
      }

      if (cipherPart.isEmpty) {
        return null;
      }

      // 2. 拉取云剪贴板原始文本
      String payloadText = cipherPart;
      if (cipherPart.contains('云') || cipherPart.contains('pasteme') || cipherPart.contains('cmd.im') || cipherPart.contains('netcut')) {
        final cloudContent = await _fetchCloudPasteRaw(cipherPart);
        if (cloudContent.isNotEmpty) {
          payloadText = cloudContent;
        }
      }

      // 3. 解密或 Gzip 解压
      String jsonStr = payloadText.trim();
      if (!jsonStr.startsWith('[') && !jsonStr.startsWith('{')) {
        for (final k in ['SrcJu', 'Juyue']) {
          final dec = HikerCryptoBridge.hikerAesDecode(k, jsonStr);
          if (dec.isNotEmpty && (dec.trim().startsWith('[') || dec.trim().startsWith('{'))) {
            jsonStr = dec.trim();
            break;
          }
        }
      }

      if (!jsonStr.startsWith('[') && !jsonStr.startsWith('{')) {
        try {
          final cleanB64 = jsonStr.replaceAll(RegExp(r'\s+'), '');
          final bytes = base64.decode(cleanB64);
          final decompressed = gzip.decode(bytes);
          jsonStr = utf8.decode(decompressed, allowMalformed: true).trim();
        } catch (_) {}
      }

      if (!jsonStr.startsWith('[') && !jsonStr.startsWith('{')) {
        return null;
      }

      final dynamic decoded = jsonDecode(jsonStr);
      final List<dynamic> items = (decoded is List) ? decoded : [decoded];
      if (items.isEmpty) {
        return null;
      }

      // 4. 同步写入 cloudimport.txt
      try {
        final cacheFile = EngineFileSystemBridge.resolveHikerFile('hiker://files/_cache/Juyue/cloudimport.txt');
        if (cacheFile != null) {
          cacheFile.parent.createSync(recursive: true);
          cacheFile.writeAsStringSync(text);
        }
      } catch (_) {}

      // 5. 读取现有 jiekou.json
      final jkFile = EngineFileSystemBridge.resolveHikerFile('hiker://files/rules/Src/Juyue/jiekou.json');
      List<dynamic> datalist = [];
      if (jkFile != null && jkFile.existsSync()) {
        try {
          final raw = jkFile.readAsStringSync().trim();
          if (raw.isNotEmpty) {
            final parsed = jsonDecode(raw);
            if (parsed is List) datalist = parsed;
          }
        } catch (_) {}
      }

      int newCount = 0;
      for (final rawItem in items) {
        if (rawItem is! Map) continue;
        final item = Map<String, dynamic>.from(rawItem);
        if (item['name'] == null) continue;

        if (item['ilk'] == null) item['ilk'] = '3';
        if (item['id'] == null) {
          item['id'] = '${DateTime.now().millisecondsSinceEpoch}_$newCount';
        }

        // 写入每个接口的扩展代码文件（支持 extstr / parse / erparse / content / code）
        final codeContent = item['extstr']?.toString() ??
            item['parse']?.toString() ??
            item['erparse']?.toString() ??
            item['content']?.toString() ??
            item['code']?.toString();

        if (codeContent != null && codeContent.trim().isNotEmpty) {
          // 【方案A · 原生单体模式】：聚阅子接口作为单体小程序的内部数据资产入库，彻底关闭自动拆分生成独立小程序
          if (item['url'] == null || item['url'].toString().trim().isEmpty) {
            item['url'] = 'hiker://files/rules/Src/Juyue/jiekou/${item['id']}.txt';
          }
          try {
            final extFile = EngineFileSystemBridge.resolveHikerFile(item['url'].toString());
            if (extFile != null) {
              extFile.parent.createSync(recursive: true);
              extFile.writeAsStringSync(codeContent);
            }
          } catch (_) {}
          item.remove('extstr');
          item.remove('parse');
          item.remove('erparse');
          item.remove('content');
          item.remove('code');
        }
        item.remove('oldid');
        item.remove('oldversion');

        final existingIdx = datalist.indexWhere(
          (d) => d is Map && (d['id']?.toString() == item['id']?.toString() || d['name']?.toString() == item['name']?.toString()),
        );
        if (existingIdx >= 0) {
          datalist[existingIdx] = item;
        } else {
          datalist.add(item);
          newCount++;
        }
      }

      final newJkContent = jsonEncode(datalist);
      if (jkFile != null) {
        jkFile.parent.createSync(recursive: true);
        jkFile.writeAsStringSync(newJkContent);
      }

      // 双轨同构落盘：同时镜像同步至聚阅√ 存储目录 (Src/Ju/jiekou.json) 保证互通
      try {
        final juFile = EngineFileSystemBridge.resolveHikerFile('hiker://files/rules/Src/Ju/jiekou.json');
        if (juFile != null) {
          juFile.parent.createSync(recursive: true);
          juFile.writeAsStringSync(newJkContent);
        }
      } catch (_) {}

      // 双轨落盘：同步至 SQLite 变量与 storage0 保证切源与书架即时识别
      for (final ruleTitle in [motherRule.title, '聚阅', '聚阅√']) {
        await AppDatabase.instance.putVar('$ruleTitle@hiker://files/rules/Src/Juyue/jiekou.json', newJkContent);
        await AppDatabase.instance.putVar('$ruleTitle@hiker://files/rules/Src/Ju/jiekou.json', newJkContent);
        await AppDatabase.instance.putVar('storage0:my:$ruleTitle:jkdatalist', newJkContent);
        await AppDatabase.instance.putVar('my:$ruleTitle:切源时间', DateTime.now().millisecondsSinceEpoch.toString());
        // 顺带清理可能残留的搜索黑名单与搜索标记，让新导入或修复后的源立即解禁生效
        await AppDatabase.instance.deleteVar('storage0:my:$ruleTitle:SrcJu_nosousuolist');
      }

      // 6. 自动激活导入的第一个有效站源为主页源
      try {
        final cfgFile = EngineFileSystemBridge.resolveHikerFile('hiker://files/rules/Src/Juyue/config.json');
        Map<String, dynamic> juConfig = {};
        if (cfgFile != null && cfgFile.existsSync()) {
          try {
            final raw = cfgFile.readAsStringSync().trim();
            if (raw.isNotEmpty) juConfig = jsonDecode(raw) as Map<String, dynamic>;
          } catch (_) {}
        }

        if (datalist.isNotEmpty) {
          final first = Map<String, dynamic>.from(datalist.first as Map);
          final groupName = first['type']?.toString().isNotEmpty == true ? first['type'].toString() : '小说';
          juConfig['homeGroup'] = groupName;
          final homeSourceS = (juConfig['homeSourceS'] is Map)
              ? Map<String, dynamic>.from(juConfig['homeSourceS'] as Map)
              : <String, dynamic>{};
          homeSourceS[groupName] = {
            'id': first['id']?.toString() ?? '',
            'name': first['name']?.toString() ?? '',
          };
          juConfig['homeSourceS'] = homeSourceS;

          final cfgContent = jsonEncode(juConfig);
          if (cfgFile != null) {
            cfgFile.parent.createSync(recursive: true);
            cfgFile.writeAsStringSync(cfgContent);
          }
          try {
            final juCfgFile = EngineFileSystemBridge.resolveHikerFile('hiker://files/rules/Src/Ju/config.json');
            if (juCfgFile != null) {
              juCfgFile.parent.createSync(recursive: true);
              juCfgFile.writeAsStringSync(cfgContent);
            }
          } catch (_) {}
          for (final ruleTitle in [motherRule.title, '聚阅', '聚阅√']) {
            await AppDatabase.instance.putVar('$ruleTitle@hiker://files/rules/Src/Juyue/config.json', cfgContent);
            await AppDatabase.instance.putVar('$ruleTitle@hiker://files/rules/Src/Ju/config.json', cfgContent);
          }
        }
      } catch (cfgErr) {
        debugPrint('[RuleImportService] 聚阅主配置更新 notice: $cfgErr');
      }

      // 方案A：自动清理历史自动拆分遗留的「聚阅 · xxx」碎片孤儿规则，恢复清爽的规则列表
      try {
        final existingRules = await AppDatabase.instance.getAllRules();
        for (final r in existingRules) {
          if (r.title.startsWith('聚阅 · ') && r.group == '聚阅') {
            await AppDatabase.instance.deleteRule(r.id);
          }
        }
      } catch (cleanErr) {
        debugPrint('[RuleImportService] 清理历史聚阅碎片规则 notice: $cleanErr');
      }

      return RuleImportResult(
        success: true,
        rules: [motherRule],
        message: '成功导入「$title」到单体「${motherRule.title}」！共入库 ${items.length} 条站源，可在聚阅内直接切源浏览。',
      );
    } catch (e) {
      debugPrint('[RuleImportService] 聚阅直通入库异常: $e');
      return null;
    }
  }

  static String _buildJuyueTemplatedFindRule(String code) {
    return r'js:$.require("hiker://page/template?rule=聚阅").home();';
  }

  static String _buildJuyueTemplatedSearchRule(String code) {
    return r'js:$.require("hiker://page/template?rule=聚阅").search();';
  }

  static String _buildJuyueTemplatedDetailRule(String code, String subType) {
    return 'js:\$.require("hiker://page/template?rule=聚阅").detail("$subType");';
  }

  static const String _juyueTemplatePageScript = r'''js:(function() {
  var g = globalThis;
  g.rc = g.rc || (typeof g.require === 'function' ? g.require : function(u, h) { return typeof g.fetchCache === 'function' ? g.fetchCache(u, h || 24) : ''; });
  g.dtfl = g.dtfl || function() { return '/* dtfl */'; };
  g.urla = g.urla || function(p, h) { return !p || /^https?:\/\//i.test(p) ? p : (h ? h.replace(/\/+$/, '') + '/' + p.replace(/^\/+/, '') : p); };
  g.color = g.color || function(t, c) { return '<font color="' + (c || '#59D2FA') + '">' + (t || '') + '</font>'; };
  g.smallR = g.smallR || function(t, c) { return '<small><font color="' + (c || '#999999') + '">' + (t || '') + '</font></small>'; };
  g.small = g.small || function(t, c) { return '<small><font color="' + (c || '#999999') + '">' + (t || '') + '</font></small>'; };
  g.strong = g.strong || function(t) { return '<strong>' + (t || '') + '</strong>'; };
  g.ss = g.ss || function(t, c) { return g.color(t, c); };
  g.toerji = g.toerji || function(u) { return u || ''; };
  g.updateJu = g.updateJu || function() {};
  g.classTop = g.classTop || function() {};
  g.gfd = g.gfd || function(u) { return u || ''; };
  g.getdTemp = g.getdTemp || function() { return ''; };
  g.safePath = g.safePath || function(p) { return p || ''; };
  g.sortArray = g.sortArray || function(arr) { return arr || []; };
  g.fetchPC = g.fetchPC || function(u, opt) { return typeof g.fetch === 'function' ? g.fetch(u, opt) : (typeof g.request === 'function' ? g.request(u, opt) : ''); };
  g.proxyPic = g.proxyPic || function(p) { return p || ''; };
  g.rulePage = g.rulePage || function() { return ''; };
  g.page = (typeof g.MY_PAGE !== 'undefined') ? g.MY_PAGE : 1;
  g.cpage = (typeof g.MY_PAGE !== 'undefined') ? g.MY_PAGE : 1;

  g.md5 = g.md5 || function(v) {
    try {
      if (typeof g.CryptoJS !== 'undefined' && g.CryptoJS.MD5) return g.CryptoJS.MD5(String(v != null ? v : '')).toString();
    } catch(_) {}
    return String(v != null ? v : '');
  };

  if (typeof g.storage0 === 'object' && g.storage0) {
    g.storage0.getMyVar = g.storage0.getMyVar || function(k, d) { return typeof g.getMyVar === 'function' ? g.getMyVar(k, d) : (g.getItem ? g.getItem(k, d) : d); };
    g.storage0.putMyVar = g.storage0.putMyVar || function(k, v) { if (typeof g.putMyVar === 'function') g.putMyVar(k, v); else if (g.setItem) g.setItem(k, v); };
  } else {
    g.storage0 = {
      getItem: function(k, d) { return typeof g.getMyVar === 'function' ? g.getMyVar(k, d) : d; },
      setItem: function(k, v) { if (typeof g.putMyVar === 'function') g.putMyVar(k, v); },
      getMyVar: function(k, d) { return typeof g.getMyVar === 'function' ? g.getMyVar(k, d) : d; },
      putMyVar: function(k, v) { if (typeof g.putMyVar === 'function') g.putMyVar(k, v); }
    };
  }

  g.jkdata = g.jkdata || {
    name: (typeof g.MY_RULE !== 'undefined' && g.MY_RULE.title) ? g.MY_RULE.title.replace(/^聚阅\s*·\s*/, '') : '',
    title: (typeof g.MY_RULE !== 'undefined' && g.MY_RULE.title) ? g.MY_RULE.title : ''
  };

  if (typeof g.$ === 'function') {
    var _orig$ = g.$;
    g.$ = function() {
      var res = (typeof _orig$ === 'function') ? _orig$.apply(null, arguments) : null;
      if (res && typeof res === 'object') {
        if (typeof res.rule !== 'function') {
          res.rule = function(r) { return String(this.url || this) + '@rule=' + (typeof r === 'function' ? '.js:(' + r.toString() + ')()' : String(r || '')); };
        }
        if (typeof res.lazyRule !== 'function') {
          res.lazyRule = function(r) { return String(this.url || this) + '@lazyRule=' + (typeof r === 'function' ? '.js:(' + r.toString() + ')()' : String(r || '')); };
        }
        return res;
      }
      var urlStr = (arguments[0] !== undefined && arguments[0] !== null) ? String(arguments[0]) : '';
      return {
        url: urlStr,
        rule: function(r) { return urlStr + '@rule=' + (typeof r === 'function' ? '.js:(' + r.toString() + ')()' : String(r || '')); },
        lazyRule: function(r) { return urlStr + '@lazyRule=' + (typeof r === 'function' ? '.js:(' + r.toString() + ')()' : String(r || '')); },
        toString: function() { return urlStr; }
      };
    };
    for (var k in _orig$) {
      if (k !== 'toString' && k !== 'rule' && k !== 'lazyRule') {
        g.$[k] = _orig$[k];
      }
    }
    g.$.toString = function(fn) {
      if (arguments.length === 0) return 'function $() { [native code] }';
      if (!fn) return '';
      if (typeof fn === 'function') {
        var args = Array.prototype.slice.call(arguments, 1);
        var passArgs = args.map(function(a) {
          try { return JSON.stringify(a); } catch(_) { return 'null'; }
        }).join(',');
        return '(' + fn.toString() + ')(' + passArgs + ')';
      }
      return String(fn);
    };
    g.$.require = g.$.require || function() { return {}; };
    g.$.fn = g.$.fn || {};
    g.$.fn.lazyRule = g.$.fn.lazyRule || function() { return ''; };
    g.$.fn.rule = g.$.fn.rule || function() { return ''; };
  }

  g.dynamicClass = g.dynamicClass || function() {
    var c = { 开启折叠: () => c, 源名称: () => c, 页码: () => c, 界面: () => c, 源码: () => c, 状态: () => c, 创建动态分类: () => c };
    return c;
  };

  function _resolveCurrentSource() {
    var currentRuleTitle = (typeof MY_RULE !== 'undefined') ? (MY_RULE.title || '') : '';
    if (globalThis._juCurrentSource && globalThis._juCurrentRuleTitle === currentRuleTitle) {
      return globalThis._juCurrentSource;
    }
    var raw = (typeof MY_RULE !== 'undefined' && MY_RULE._sourcePayload) ? MY_RULE._sourcePayload : {};
    if (!raw.extstr && typeof MY_RULE !== 'undefined') {
      var sj = MY_RULE.source_json || MY_RULE.sourceJson;
      if (sj) {
        try { raw = (typeof sj === 'object') ? sj : JSON.parse(sj); } catch(_) {}
      }
    }
    if (!raw.extstr && raw.url && typeof globalThis.readFile === 'function') {
      try { raw.extstr = globalThis.readFile(raw.url); } catch(_) {}
    }
    function _safeEval(c) {
      if (!c || typeof c !== 'string' || !c.trim()) return {};
      try { return eval('(' + c + ')'); } catch (e) { try { return eval(c); } catch (_) { return {}; } }
    }
    var p = typeof raw.parse === 'object' && raw.parse ? raw.parse : _safeEval(raw.parse);
    var ep = typeof raw.erparse === 'object' && raw.erparse ? raw.erparse : _safeEval(raw.erparse);
    if (raw.extstr) {
      var clean = String(raw.extstr).replace(/\blet\s+/g, 'var ').replace(/\bconst\s+/g, 'var ');
      try {
        var fn = new Function(clean + '\nreturn { parse: (typeof parse !== "undefined" ? parse : null), erparse: (typeof erparse !== "undefined" ? erparse : null) };');
        var res = fn();
        if (res && res.parse) p = Object.assign({}, res.parse, p);
        if (res && res.erparse) ep = Object.assign({}, res.erparse, ep);
      } catch (fnErr) {
        try {
          var parseTarget = null, erparseTarget = null;
          eval(clean.replace(/\bvar\s+parse\s*=/g, 'parseTarget =').replace(/\bvar\s+erparse\s*=/g, 'erparseTarget ='));
          if (parseTarget) p = Object.assign({}, parseTarget, p);
          if (erparseTarget) ep = Object.assign({}, erparseTarget, ep);
        } catch (evalErr) {
          if (typeof log === 'function') log('聚阅模板子源 extstr 解析提示: ' + (fnErr ? fnErr.message : '') + ' / ' + (evalErr ? evalErr.message : ''));
        }
      }
    }
    var pub = typeof raw.public === 'object' && raw.public ? raw.public : _safeEval(raw.public);
    globalThis.公共 = pub;
    globalThis._juCurrentRuleTitle = currentRuleTitle;
    globalThis._juCurrentSource = Object.assign({}, p, ep, { 公共: pub });
    return globalThis._juCurrentSource;
  }
  globalThis._resolveCurrentSource = _resolveCurrentSource;

  var engine = {
    home: function() {
      var s = _resolveCurrentSource();
      var d = [];
      try {
        if (typeof s['主页'] === 'function') d = s['主页']() || [];
        else if (typeof s.home === 'function') d = s.home() || [];
        else if (s['静态分类'] && typeof s['分类'] === 'function') {
          var first = typeof s['静态分类'] === 'string' ? (s['静态分类'].split('#')[0] || '') : '';
          d = s['分类'](first, 1) || [];
        } else if (typeof s['频道'] === 'object' && s['频道']) {
          d = [{ title: (s['作者'] || '聚阅') + ' · 频道首页', url: 'hiker://empty', col_type: 'text_center_1' }];
        } else {
          var ruleName = (typeof MY_RULE !== 'undefined' && MY_RULE.title) ? MY_RULE.title : '当前小程序';
          d = [{
            title: '““””<b><font color="#13B66A">' + ruleName + '</font></b>',
            desc: '该源未提供独立首页，请使用顶部搜索框检索内容',
            col_type: 'text_center_1',
            url: 'hiker://empty'
          }];
        }
      } catch (e) {
        d = [{ title: '主页加载异常: ' + e.message, desc: '请下拉刷新重试', url: 'hiker://empty', col_type: 'text_center_1' }];
      }
      setResult(d);
      return d;
    },
    search: function() {
      var s = _resolveCurrentSource();
      var kw = (typeof KEYWORD !== 'undefined') ? KEYWORD : ((typeof MY_KEYWORD !== 'undefined') ? MY_KEYWORD : '');
      var page = (typeof MY_PAGE !== 'undefined') ? MY_PAGE : 1;
      globalThis.name = kw; globalThis.page = page; globalThis.KEYWORD = kw; globalThis.MY_PAGE = page;
      var d = [];
      try {
        if (typeof s['搜索'] === 'function') d = s['搜索'](kw, page) || [];
        else if (typeof s.search === 'function') d = s.search(kw, page) || [];
      } catch (e) {
        d = [{ title: '搜索异常: ' + e.message, desc: '关键词: ' + kw, url: 'hiker://empty', col_type: 'text_center_1' }];
      }
      setResult(d);
      return d;
    },
    detail: function(subType) {
      var s = _resolveCurrentSource();
      var surl = (typeof MY_URL !== 'undefined') ? MY_URL : '';
      globalThis.surl = surl; globalThis.url = surl; globalThis.MY_URL = surl;
      try {
        var res = (typeof s['二级'] === 'function') ? s['二级'](surl) : (typeof s.detail === 'function' ? s.detail(surl) : null);
        if (!res) {
          setResult([]);
        } else if (Array.isArray(res)) {
          setResult(res);
        } else {
          var d = [];
          var title = res.detail1 || (typeof MY_PARAMS !== 'undefined' ? MY_PARAMS.title : '') || MY_RULE.title;
          var cover = res.img || (typeof MY_PARAMS !== 'undefined' ? MY_PARAMS.img : '') || '';
          var desc = res.detail2 || res.desc || '';
          d.push({ title: title, desc: desc, pic_url: cover, url: cover || 'hiker://empty', col_type: 'pic_1_card' });
          var isNovel = subType === '小说' || res.type === '小说';
          var lines = res.line || ['播放列表'];
          var rawLists = Array.isArray(res.list) ? (Array.isArray(res.list[0]) ? res.list : [res.list]) : [];
          rawLists.forEach(function(list, idx) {
            if (lines[idx]) d.push({ title: lines[idx], col_type: 'text_1' });
            (list || []).forEach(function(ep) {
              var itemUrl = ep.url;
              if (isNovel) {
                itemUrl = itemUrl + '#readTheme#';
              } else if (!itemUrl.includes('@lazyRule=')) {
                itemUrl = itemUrl + '@lazyRule=.js:$.require("hiker://page/template?rule=聚阅").lazy(input);';
              }
              d.push({ title: ep.title, url: itemUrl, col_type: isNovel ? 'text_2' : 'text_3' });
            });
          });
          setResult(d);
        }
      } catch (e) {
        setResult([{ title: '详情解析异常: ' + e.message, desc: surl, url: 'hiker://empty', col_type: 'text_center_1' }]);
      }
    },
    lazy: function(input) {
      var s = _resolveCurrentSource();
      var rawInput = (typeof input !== 'undefined' && input) ? input : ((typeof globalThis.input !== 'undefined') ? globalThis.input : '');
      try {
        if (typeof s['解析'] === 'function') return s['解析'](rawInput);
        if (typeof s.lazy === 'function') return s.lazy(rawInput);
        return rawInput;
      } catch (e) {
        return 'toast://解析失败: ' + (e.message || String(e));
      }
    }
  };

  $.exports = engine;
  return engine;
})();''';

  static HikerRule _createJuyueTemplateHostRule() {
    return HikerRule(
      id: HikerRule.generateStableId('聚阅'),
      title: '聚阅',
      author: 'DeepCloud',
      version: '20261123',
      group: '聚阅',
      url: 'hiker://empty',
      colType: 'text_1',
      findRule: '''js:(function(){
        var d = [];
        d.push({
          title: '““””<b><font color="#13B66A">聚阅 · 规则模板中枢</font></b>',
          desc: '海阔视界聚阅子源解耦与模板运行容器',
          col_type: 'text_center_1',
          url: 'hiker://empty'
        });
        d.push({
          title: '💡 使用说明',
          desc: '复制任意聚阅口令，在主界面点击导入，系统将自动批量解耦为独立小程序并归入【聚阅】分组。',
          col_type: 'text_1',
          url: 'hiker://empty'
        });
        d.push({
          title: '✨ 原生分组',
          desc: '无需在此套娃看片，请返回主界面点击顶部【聚阅】分组，直接使用各个独立小程序！',
          col_type: 'text_1',
          url: 'hiker://empty'
        });
        setResult(d);
      })()''',
      searchUrl: 'hiker://empty?s=**',
      searchFind: '''js:setResult([{ title: '请在外部【聚阅】分组直接使用系统聚搜', col_type: 'text_1' }]);''',
      pages: jsonEncode([
        {
          'name': 'import',
          'path': 'import',
          'rule': "js:(function(){ return 'toast://请直接在软件主界面粘贴口令，系统将自动批量解耦！'; })();"
        },
        {
          'name': 'template',
          'path': 'template',
          'rule': _juyueTemplatePageScript,
        }
      ]),
    );
  }

  @visibleForTesting
  static HikerRule createJuyueTemplateHostRuleForTest() => _createJuyueTemplateHostRule();

  @visibleForTesting
  static String buildJuyueTemplatedFindRuleForTest(String code) => _buildJuyueTemplatedFindRule(code);

  @visibleForTesting
  static String buildJuyueTemplatedSearchRuleForTest(String code) => _buildJuyueTemplatedSearchRule(code);

  @visibleForTesting
  static String buildJuyueTemplatedDetailRuleForTest(String code, String subType) => _buildJuyueTemplatedDetailRule(code, subType);
}
