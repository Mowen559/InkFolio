import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../network/http_client.dart';
import '../database/app_database.dart';
import '../../domain/models/rule.dart';
import '../engine/js_engine.dart';
import '../engine/sandbox/hiker_crypto_bridge.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';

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

    // 2. 海阔视界标准分享口令 ￥home_rule_v2￥ 等
    if (RegExp(r'￥[a-zA-Z0-9_]+￥').hasMatch(text) ||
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
    if (text.contains('￥home_rule_v2￥')) return '标准小程序 V2';
    if (text.contains('￥home_rule￥')) return '标准小程序';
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
      return await _handleRuleInterfaceImport(text);
    }

    try {
      final List<HikerRule> parsedRules = await resolveRulesFromText(text);
      if (parsedRules.isEmpty) {
        return RuleImportResult(success: false, message: '未能识别出有效的海阔小程序规则');
      }

      // 批量持久化入库
      for (final rule in parsedRules) {
        await AppDatabase.instance.insertOrUpdateRule(rule);
      }

      // 导入成功后自动将新导入的小程序置为当前活跃规则，实现无缝即时切换
      if (parsedRules.isNotEmpty) {
        await AppDatabase.instance.setActiveRuleId(parsedRules.first.id);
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
        // 尝试从网页中提取 pre/code 标签或直接解包
        final preMatch = RegExp(r'<pre[^>]*>([\s\S]*?)<\/pre>', caseSensitive: false).firstMatch(resp);
        final rawContent = preMatch != null ? preMatch.group(1)! : resp;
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

    // 5. 探测 ￥ 分享口令（如 ￥home_rule_v2￥...）
    final hikerTokenMatch = RegExp(r'￥([a-zA-Z0-9_]+)￥([\s\S]+)').firstMatch(current);
    if (hikerTokenMatch != null) {
      final tag = hikerTokenMatch.group(1)!;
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
      final b64Str = b64Match.group(1)!.replaceAll(RegExp(r'\s+'), '');
      final decodedText = _safeDecodeBase64(b64Str);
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

      // 3. 校验母体小程序是否存在
      final allRules = await AppDatabase.instance.getAllRules();
      HikerRule? motherRule;
      for (final r in allRules) {
        if (r.title == targetRule || r.title.contains(targetRule) || targetRule.contains(r.title)) {
          motherRule = r;
          break;
        }
      }

      if (motherRule == null) {
        return RuleImportResult(
          success: false,
          message: '此接口依赖母体小程序「$targetRule」，请先在规则管理中导入「$targetRule」母体小程序后再导入此接口。',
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
          handledDirect = true;
          directMessage = juyueRes.message;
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
        final preMatch = RegExp(r'<pre[^>]*>([\s\S]*?)<\/pre>', caseSensitive: false).firstMatch(html);
        return (preMatch != null ? preMatch.group(1)! : html).trim();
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
      // 1. 提取密文
      final parts = contentPart.split('￥').map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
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

        // 写入每个接口的扩展代码文件
        if (item['extstr'] != null && item['url'] != null) {
          try {
            final extFile = EngineFileSystemBridge.resolveHikerFile(item['url'].toString());
            if (extFile != null) {
              extFile.parent.createSync(recursive: true);
              extFile.writeAsStringSync(item['extstr'].toString());
            }
          } catch (_) {}
          item.remove('extstr');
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

      // 双轨落盘：同步至 SQLite 变量与 storage0 保证切源与书架即时识别
      for (final ruleTitle in [motherRule.title, '聚阅']) {
        await AppDatabase.instance.putVar('$ruleTitle@hiker://files/rules/Src/Juyue/jiekou.json', newJkContent);
        await AppDatabase.instance.putVar('storage0:my:$ruleTitle:jkdatalist', newJkContent);
        await AppDatabase.instance.putVar('my:$ruleTitle:切源时间', DateTime.now().millisecondsSinceEpoch.toString());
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
          await AppDatabase.instance.putVar('${motherRule.title}@hiker://files/rules/Src/Juyue/config.json', cfgContent);
        }
      } catch (cfgErr) {
        debugPrint('[RuleImportService] 聚阅主配置更新 notice: $cfgErr');
      }

      return RuleImportResult(
        success: true,
        rules: [motherRule],
        message: '成功导入「$title」到母体「${motherRule.title}」！共入库 ${items.length} 条站源，已自动完成主源激活！',
      );
    } catch (e) {
      debugPrint('[RuleImportService] 聚阅直通入库异常: $e');
      return null;
    }
  }
}
