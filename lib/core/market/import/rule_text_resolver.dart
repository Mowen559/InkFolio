import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../../domain/dsl/deep_page_models.dart';
import '../../../domain/models/rule.dart';
import '../../network/http_client.dart';
import '../cloud_share_drive_service.dart';
import '../rule_command_splitter.dart';
import 'rule_command_classifier.dart';
import 'rule_large_json_isolate_helper.dart';

/// 规则口令递归解包器（云剪贴板 / ￥home_rule￥ / Base64 / HTTP / JSON，支持多口令批量拆包）
class RuleTextResolver {
  RuleTextResolver._();

  @visibleForTesting
  static Future<HttpTextFetchResult> Function(String url)? testTextFetcher;

  static Future<HttpTextFetchResult> _fetchRuleUrlDetailed(String url) {
    if (testTextFetcher != null) return testTextFetcher!(url);
    return AppHttpClient.instance.fetchTextDetailed(url, timeoutMs: 15000);
  }

  static String? _extractFirstHttpUrl(String raw) =>
      RegExp(r'''(https?:\/\/[^\s"'<>]+)''').firstMatch(raw)?.group(1)?.trim();

  static Future<List<HikerRule>> _resolveRemoteRuleUrl(
    String targetUrl, {
    required int depth,
  }) async {
    final res = await _fetchRuleUrlDetailed(targetUrl);
    if (res.body.trim().isNotEmpty) {
      try {
        return await resolveRulesFromText(res.body, depth: depth + 1);
      } catch (e) {
        final code = res.statusCode;
        if (code != null && code >= 400) {
          throw Exception('未能从规则直链下载到有效规则内容 (HTTP $code): $targetUrl');
        }
        rethrow;
      }
    }
    final reason = res.error ?? (res.statusCode != null ? 'HTTP ${res.statusCode}' : null);
    final suffix = (reason != null && reason.isNotEmpty) ? ' ($reason)' : '';
    throw Exception('未能从规则直链下载到有效规则内容$suffix: $targetUrl');
  }

  /// 递归多层解包，最终提纯出 HikerRule 列表
  static Future<List<HikerRule>> resolveRulesFromText(
    String input, {
    int depth = 0,
  }) async {
    final batch = await resolveBatchWithErrors(input, depth: depth);
    if (batch.rules.isNotEmpty) return batch.rules;
    if (batch.errors.isNotEmpty) {
      throw Exception(batch.errors.first);
    }
    throw Exception('未能识别该口令或规则格式');
  }

  /// 批量容错解析：拆分多条口令并在有限并发内逐条解包，单条失败不阻断其余成功条目
  static Future<({List<HikerRule> rules, List<String> errors})> resolveBatchWithErrors(
    String input, {
    int depth = 0,
  }) async {
    if (depth > 6) {
      return (rules: const <HikerRule>[], errors: const ['口令递归解包层级超过限制']);
    }

    String current = input.trim();
    if (current.startsWith('\uFEFF')) {
      current = current.substring(1).trim();
    }
    if (current.isEmpty) {
      return (rules: const <HikerRule>[], errors: const ['输入内容为空']);
    }

    if (depth == 0 && RuleLargeJsonIsolateHelper.isCandidateLargeJson(current)) {
      final bgRules = await RuleLargeJsonIsolateHelper.tryParseInBackground(current);
      if (bgRules != null && bgRules.isNotEmpty) {
        return (rules: bgRules, errors: const <String>[]);
      }
    }

    if (depth <= 1) {
      final units = RuleCommandSplitter.splitCommandUnits(current);
      if (units.length > 1) {
        return _resolveUnitsBounded(units, depth: depth);
      }
    }

    try {
      final rules = await _resolveSingleUnit(current, depth: depth);
      return (rules: rules, errors: const <String>[]);
    } catch (e) {
      return (rules: const <HikerRule>[], errors: <String>[_cleanErrorMessage(e)]);
    }
  }

  static Future<({List<HikerRule> rules, List<String> errors})> _resolveUnitsBounded(
    List<String> units, {
    required int depth,
  }) async {
    final allRules = <HikerRule>[];
    final allErrors = <String>[];
    const batchSize = 4;

    for (int i = 0; i < units.length; i += batchSize) {
      final slice = units.sublist(i, (i + batchSize).clamp(0, units.length));
      final results = await Future.wait(
        slice.map((unit) async {
          try {
            final nested = await resolveBatchWithErrors(unit, depth: depth + 1);
            return nested;
          } catch (e) {
            final preview = RuleCommandClassifier.extractSingleRuleTitlePreview(unit);
            return (
              rules: const <HikerRule>[],
              errors: <String>['「$preview」${_cleanErrorMessage(e)}'],
            );
          }
        }),
      );
      for (int j = 0; j < results.length; j++) {
        final r = results[j];
        allRules.addAll(r.rules);
        if (r.errors.isNotEmpty) {
          final preview = RuleCommandClassifier.extractSingleRuleTitlePreview(slice[j]);
          for (final err in r.errors) {
            allErrors.add(err.startsWith('「') ? err : '「$preview」$err');
          }
        }
      }
    }
    return (rules: allRules, errors: allErrors);
  }

  static String _cleanErrorMessage(Object error) =>
      error.toString().replaceFirst(RegExp(r'^Exception:\s*'), '').trim();

  static Future<List<HikerRule>> _resolveSingleUnit(
    String current, {
    required int depth,
  }) async {
    if (depth > 6) {
      throw Exception('口令递归解包层级超过限制');
    }

    if (current.startsWith('dcapp1:') || current.startsWith('dcapp1j:')) {
      final map = DeepAppPackage.decodeShareCommandMap(current);
      final batch = RuleCommandSplitter.tryParseJsonPayload(jsonEncode(map));
      if (batch != null && batch.rules.isNotEmpty) return batch.rules;
    }

    final cloudShare = CloudShareDriveService.parseShareUri(current);
    if (cloudShare != null) {
      final pulled = await CloudShareDriveService.instance.pullPublicFile(
        cloudShare.code,
        password: cloudShare.password,
      );
      if (pulled.fileType == 'NATIVE_RULE' && (pulled.contentText ?? '').trim().isNotEmpty) {
        return await resolveRulesFromText(pulled.contentText!, depth: depth + 1);
      }
      throw Exception('该分享码对应全量规则备份，请在主导入弹窗中直接触发恢复');
    }

    final parsedJson = RuleCommandSplitter.tryParseJsonPayload(current);
    if (parsedJson != null) {
      final collected = <HikerRule>[...parsedJson.rules];
      if (parsedJson.nestedCommands.isNotEmpty) {
        final nested = await _resolveUnitsBounded(parsedJson.nestedCommands, depth: depth + 1);
        collected.addAll(nested.rules);
      }
      if (collected.isNotEmpty) return collected;
    }

    final pasteMeMatch = RegExp(
      r'(?:https?:\/\/pasteme(?:\.tyrantg\.com|\.cn|\.net)?\/|云6[o0]+le\/)([a-zA-Z0-9_\-\/@]+)',
      caseSensitive: false,
    ).firstMatch(current);
    if (pasteMeMatch != null) {
      final pathPart = pasteMeMatch.group(1)!;
      final segments = pathPart.split('/').where((s) => s.isNotEmpty).toList();
      final codeParamWithAt = segments.isNotEmpty ? segments.last : pathPart;
      final codeId = codeParamWithAt.split('@').first;
      String codeParam = codeParamWithAt;
      if (!codeParamWithAt.contains('@') && segments.length >= 2) {
        final pwd = segments[segments.length - 2];
        if (pwd != 'xxxxxx' && pwd != 'pasteme.tyrantg.com') {
          codeParam = '$codeId@$pwd';
        }
      }
      final apiUrl = 'https://pasteme.tyrantg.com/api/getContent/$codeParam';
      debugPrint('[RuleImportService] 请求 PasteMe 云剪贴板: $apiUrl');
      final resp =
          await AppHttpClient.instance.fetchText(apiUrl, timeoutMs: 12000);
      if (resp.isNotEmpty) {
        try {
          final json = jsonDecode(resp);
          if (json is Map && json['data'] != null) {
            return await resolveRulesFromText(
              json['data'].toString(),
              depth: depth + 1,
            );
          }
        } catch (_) {}
      }
      throw Exception('无法从 PasteMe 云剪贴板获取有效规则内容');
    }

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
      final resp =
          await AppHttpClient.instance.fetchText(apiUrl, timeoutMs: 12000);
      if (resp.isNotEmpty) {
        final boxMatch = RegExp(
              r'<(?:div|pre)[^>]*class=["\x27]test_box["\x27][^>]*>([\s\S]*?)<\/(?:div|pre)>',
              caseSensitive: false,
            ).firstMatch(resp) ??
            RegExp(r'<pre[^>]*>([\s\S]*?)<\/pre>', caseSensitive: false)
                .firstMatch(resp);
        final rawContent = boxMatch != null ? boxMatch.group(1)! : resp;
        return await resolveRulesFromText(
          rawContent.trim(),
          depth: depth + 1,
        );
      }
      throw Exception('无法从 cmd.im 获取有效规则内容');
    }

    final netCutMatch = RegExp(
      r'(?:https?:\/\/(?:www\.)?(?:netcut\.cn|textdb\.online)\/|(?:https?:\/\/)?云2[o0]+le\/(?:apidb\/)?|apidb\/)([a-zA-Z0-9_\-]+)',
      caseSensitive: false,
    ).firstMatch(current);
    if (netCutMatch != null) {
      final codeId = netCutMatch.group(1)!;
      final apiUrl = 'https://netcut.cn/api/note/data/?note_id=$codeId';
      debugPrint('[RuleImportService] 请求 NetCut 云剪贴板: $apiUrl');
      final resp =
          await AppHttpClient.instance.fetchText(apiUrl, timeoutMs: 12000);
      if (resp.isNotEmpty) {
        try {
          final json = jsonDecode(resp);
          if (json is Map &&
              json['data'] != null &&
              json['data']['note_content'] != null) {
            return await resolveRulesFromText(
              json['data']['note_content'].toString(),
              depth: depth + 1,
            );
          }
        } catch (_) {}
      }
      throw Exception('无法从 NetCut 云剪贴板获取有效规则内容');
    }

    final hikerTokenMatch =
        RegExp(r'[￥¥]\s*([a-zA-Z0-9_]+)\s*[￥¥]\s*([\s\S]+)').firstMatch(current);
    if (hikerTokenMatch != null) {
      final tag = hikerTokenMatch.group(1)!.trim();
      final payload = hikerTokenMatch.group(2)!.trim();
      if (tag == 'home_rule_url') {
        final targetUrl = _extractFirstHttpUrl(payload) ?? payload;
        debugPrint('[RuleImportService] 提取到 home_rule_url: $targetUrl');
        return await _resolveRemoteRuleUrl(targetUrl, depth: depth);
      }
      return await resolveRulesFromText(payload, depth: depth + 1);
    }

    final b64Match = RegExp(
      r'(?:base64:\/\/|rule:\/\/)(?:@[^@]+@)?([a-zA-Z0-9+/=_\-\r\n\s]+)',
      caseSensitive: false,
    ).firstMatch(current);
    if (b64Match != null) {
      final rawB64 = b64Match.group(1)!.replaceAll(RegExp(r'\s+'), '');
      final b64Clean = rawB64.replaceAll(RegExp(r'[^a-zA-Z0-9+/=_\-]'), '');
      final decodedText = safeDecodeBase64(b64Clean);
      if (decodedText != null && decodedText.isNotEmpty) {
        return await resolveRulesFromText(decodedText, depth: depth + 1);
      }
    }

    if (current.toLowerCase().startsWith('rule://')) {
      final inner = current.substring(7).trim();
      if (inner.isNotEmpty && inner != current) {
        return await resolveRulesFromText(inner, depth: depth + 1);
      }
    }

    if (current.startsWith('http://') || current.startsWith('https://')) {
      final url = _extractFirstHttpUrl(current);
      if (url != null) {
        debugPrint('[RuleImportService] 尝试请求 HTTP 规则直链: $url');
        return await _resolveRemoteRuleUrl(url, depth: depth);
      }
    }

    final jsonSubMatch = RegExp(r'(\{|\[)[\s\S]*(\}|\])').firstMatch(current);
    if (jsonSubMatch != null) {
      final rules = tryParseJsonToRules(jsonSubMatch.group(0)!);
      if (rules != null && rules.isNotEmpty) return rules;
    }

    if (current.length > 30 &&
        RegExp(r'^[a-zA-Z0-9+/=_\-\r\n\s]+$').hasMatch(current)) {
      final b64Clean = current.replaceAll(RegExp(r'\s+'), '');
      final decoded = safeDecodeBase64(b64Clean);
      if (decoded != null && decoded.isNotEmpty) {
        final rules = tryParseJsonToRules(decoded);
        if (rules != null && rules.isNotEmpty) return rules;
      }
    }

    throw Exception('未能识别该口令或规则格式');
  }

  /// 提取云剪贴板原始 Base64 文本 (不预先解包)
  static Future<String> fetchCloudPasteRaw(String input) async {
    final text = input.trim();
    final m5 = RegExp(
      r'(?:https?:\/\/(?:www\.)?cmd\.im\/|云5[o0]+le\/)([a-zA-Z0-9_\-\/]+)',
      caseSensitive: false,
    ).firstMatch(text);
    if (m5 != null) {
      final codeId = m5.group(1)!.split('/').where((s) => s.isNotEmpty).last;
      final html = await AppHttpClient.instance
          .fetchText('https://cmd.im/$codeId', timeoutMs: 12000);
      if (html.isNotEmpty) {
        final boxMatch = RegExp(
              r'<(?:div|pre)[^>]*class=["\x27]test_box["\x27][^>]*>([\s\S]*?)<\/(?:div|pre)>',
              caseSensitive: false,
            ).firstMatch(html) ??
            RegExp(r'<pre[^>]*>([\s\S]*?)<\/pre>', caseSensitive: false)
                .firstMatch(html);
        return (boxMatch != null ? boxMatch.group(1)! : html).trim();
      }
    }

    final m6 = RegExp(
      r'(?:https?:\/\/pasteme(?:\.tyrantg\.com|\.cn|\.net)?\/|云6[o0]+le\/)([a-zA-Z0-9_\-\/@]+)',
      caseSensitive: false,
    ).firstMatch(text);
    if (m6 != null) {
      final codeParam =
          m6.group(1)!.split('/').where((s) => s.isNotEmpty).last;
      final resp = await AppHttpClient.instance.fetchText(
        'https://pasteme.tyrantg.com/api/getContent/$codeParam',
        timeoutMs: 12000,
      );
      if (resp.isNotEmpty) {
        try {
          final j = jsonDecode(resp);
          if (j is Map && j['data'] != null) {
            return j['data'].toString().trim();
          }
        } catch (_) {}
      }
    }

    final m2 = RegExp(
      r'(?:https?:\/\/(?:www\.)?(?:netcut\.cn|textdb\.online)\/|(?:https?:\/\/)?云2[o0]+le\/(?:apidb\/)?|apidb\/)([a-zA-Z0-9_\-]+)',
      caseSensitive: false,
    ).firstMatch(text);
    if (m2 != null) {
      final codeId = m2.group(1)!;
      final tdb = await AppHttpClient.instance
          .fetchText('https://textdb.online/$codeId', timeoutMs: 12000);
      if (tdb.length > 5) return tdb.trim();
      final netcut = await AppHttpClient.instance.fetchText(
        'https://netcut.cn/api/note/data/?note_id=$codeId',
        timeoutMs: 12000,
      );
      if (netcut.isNotEmpty) {
        try {
          final j = jsonDecode(netcut);
          if (j is Map &&
              j['data'] != null &&
              j['data']['note_content'] != null) {
            return j['data']['note_content'].toString().trim();
          }
        } catch (_) {}
      }
    }

    return text;
  }

  static List<HikerRule>? tryParseJsonToRules(String jsonStr) {
    try {
      final dynamic decoded = jsonDecode(jsonStr);
      if (decoded is Map<String, dynamic>) {
        if (decoded['rules'] is List) {
          return _parseRuleList(decoded['rules'] as List);
        }
        if (decoded['data'] is List) {
          return _parseRuleList(decoded['data'] as List);
        }
        if (decoded['rule'] is Map<String, dynamic>) {
          return [
            HikerRule.fromJson(decoded['rule'] as Map<String, dynamic>)
          ];
        }
        if (decoded.containsKey('title') ||
            decoded.containsKey('rule_name') ||
            decoded.containsKey('name') ||
            decoded.containsKey('find_rule') ||
            decoded.containsKey('url')) {
          return [HikerRule.fromJson(decoded)];
        }
      }
      if (decoded is List) return _parseRuleList(decoded);
    } catch (_) {}
    return null;
  }

  static List<HikerRule> _parseRuleList(List<dynamic> list) {
    final rules = <HikerRule>[];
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
  static String? safeDecodeBase64(String input) {
    String normalize(String raw) {
      var normalized = raw.replaceAll('-', '+').replaceAll('_', '/');
      while (normalized.length % 4 != 0) {
        normalized += '=';
      }
      return normalized;
    }

    try {
      return utf8.decode(base64Decode(normalize(input)));
    } catch (_) {
      try {
        return latin1.decode(base64Decode(normalize(input)));
      } catch (_) {
        return null;
      }
    }
  }
}
