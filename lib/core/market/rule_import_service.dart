import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../network/http_client.dart';
import '../database/app_database.dart';
import '../../domain/models/rule.dart';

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

  /// 核心入口：解析文本并自动入库
  Future<RuleImportResult> parseAndImport(String rawInput) async {
    final text = rawInput.trim();
    if (text.isEmpty) {
      return RuleImportResult(success: false, message: '输入内容为空');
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
}
