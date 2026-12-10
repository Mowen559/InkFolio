import 'dart:convert';
import '../../../domain/models/rule_item.dart';
import '../hiker_action_parser.dart';

/// 页面参数提取、空 URL 守卫与交互弹窗提示词提取辅助器
class ActionParamsAndPrompt {
  ActionParamsAndPrompt._();

  static bool isNoOpEmptyUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty || trimmed == 'hiker://empty') return true;
    if (HikerActionParser.parseReaderNavigation(trimmed) != null) return false;
    final stripped = trimmed.replaceAll(RegExp(r'#[a-zA-Z0-9_-]+#'), '').trim();
    if ((stripped.isEmpty || stripped == 'hiker://empty') &&
        !trimmed.contains('lazyRule=') &&
        !trimmed.contains('lazy=') &&
        !trimmed.contains('rule=') &&
        !trimmed.contains('input://') &&
        !trimmed.contains('select://') &&
        !trimmed.contains('confirm://') &&
        !trimmed.contains('js:')) {
      return true;
    }
    return false;
  }

  /// 解析子页面 (`hiker://page/{path}`) 沙箱执行时的实际 MY_URL：
  /// 优先级：URL 查询参数 `?realurl=` / `?url=` > 当前条目 `item.extra['url']` > 原 `targetUrl`
  static String resolveSubpageExecutionUrl(String targetUrl, RuleItem? item) {
    if (!targetUrl.startsWith('hiker://page/')) return targetUrl;
    try {
      final clean = targetUrl.replaceAll(RegExp(r'#[^&#]*#?'), '');
      final qIdx = clean.indexOf('?');
      if (qIdx != -1) {
        final uri = Uri.tryParse('http://dummy?${clean.substring(qIdx + 1)}');
        final queryReal =
            (uri?.queryParameters['realurl'] ?? uri?.queryParameters['url'] ?? '').trim();
        if (queryReal.isNotEmpty &&
            queryReal != 'hiker://empty' &&
            !queryReal.startsWith('hiker://page/')) {
          return queryReal;
        }
      }
    } catch (_) {}
    final extraUrl = item?.extra['url']?.toString().trim() ?? '';
    if (extraUrl.isNotEmpty &&
        extraUrl != 'hiker://empty' &&
        !extraUrl.startsWith('hiker://page/')) {
      return extraUrl;
    }
    return targetUrl;
  }

  /// 提取并深度聚合页面级参数 (PageParams / MY_PARAMS)
  static Map<String, dynamic> extractPageParams(
    RuleItem? item,
    String? targetUrl, [
    Map<String, dynamic>? inheritedParams,
  ]) {
    final merged = <String, dynamic>{};

    if (inheritedParams != null && inheritedParams.isNotEmpty) {
      merged.addAll(inheritedParams);
    }

    if (item != null && item.extra.isNotEmpty) {
      for (final entry in item.extra.entries) {
        final k = entry.key;
        final v = entry.value;
        if ((k == 'pageParams' || k == 'params') && v is Map) {
          merged.addAll(Map<String, dynamic>.from(v));
        } else if ((k == 'pageParams' || k == 'params') && v is String) {
          try {
            final parsed = jsonDecode(v);
            if (parsed is Map) merged.addAll(Map<String, dynamic>.from(parsed));
          } catch (_) {}
        } else {
          merged[k] = v;
        }
      }
    }

    if (item != null && item.title.isNotEmpty && !merged.containsKey('title')) {
      merged['title'] = item.title;
    }

    if (targetUrl != null && targetUrl.isNotEmpty) {
      try {
        final clean = targetUrl.split('#')[0];
        final qIdx = clean.indexOf('?');
        if (qIdx != -1) {
          final pairs = clean.substring(qIdx + 1).split('&');
          for (final pair in pairs) {
            if (pair.isEmpty) continue;
            final kv = pair.split('=');
            final k = Uri.decodeQueryComponent(kv[0]);
            final v = kv.length > 1 ? Uri.decodeQueryComponent(kv[1]) : '';
            merged[k] = v;
          }
        }
      } catch (_) {}
    }

    return merged;
  }

  static final RegExp _percentSequenceRegex = RegExp(r'(?:%[0-9A-Fa-f]{2})+');
  static final RegExp _interactionSchemeRegex = RegExp(r'^(?:input|select|confirm):\/\/');
  static final RegExp _selectScriptSuffixRegex =
      RegExp(r'@(?:lazyRule=|lazy=|rule=|webLazyRule=|\.?js:)[\s\S]*$');
  static final RegExp _selectTrailingTagRegex = RegExp(r'(?:#[A-Za-z0-9_=-]+#)+$');
  static final RegExp _asciiOptionListRegex =
      RegExp(r'^[A-Za-z0-9_.\-/:%?=&]+(?:,[A-Za-z0-9_.\-/:%?=&]+)+$');

  /// 安全解码 URL percent 编码片段：合法 UTF-8 序列完整解码，若含孤立字面 `%`（如 `100%`）则保留并继续解码其余部分
  static String safeDecodeUriComponent(String raw) {
    if (!raw.contains('%')) return raw;
    try {
      return Uri.decodeComponent(raw);
    } catch (_) {
      return raw.replaceAllMapped(_percentSequenceRegex, (m) {
        final token = m.group(0)!;
        final bytes = <int>[
          for (int i = 0; i < token.length; i += 3) int.parse(token.substring(i + 1, i + 3), radix: 16),
        ];
        return utf8.decode(bytes, allowMalformed: true);
      });
    }
  }

  /// 剥离 select:// 的头部和末尾脚本/修饰符，并拆分为标题与选项主体。
  /// 当未提供标题且选项自身携带 `?pwd=...` 等查询串时，不会把前几项误判为标题。
  static ({String prompt, String optionsPart}) splitSelectPromptAndOptions(
    String rawUrl, {
    required String defaultPrompt,
  }) {
    final trimmed = rawUrl.trim();
    final withoutScript = trimmed.replaceFirst(_selectScriptSuffixRegex, '');
    final clean = withoutScript
        .replaceFirst(_selectTrailingTagRegex, '')
        .replaceFirst(RegExp(r'^select:\/\/'), '')
        .trim();
    if (clean.isEmpty || clean.startsWith('{')) {
      return (prompt: defaultPrompt, optionsPart: '');
    }

    final queryIdx = clean.indexOf('?');
    if (queryIdx == -1) {
      final decoded = safeDecodeUriComponent(clean).trim();
      if (clean.contains(',') ||
          clean.contains('&&') ||
          decoded.contains(',') ||
          decoded.contains('&&') ||
          decoded.isEmpty ||
          decoded.startsWith('{')) {
        return (prompt: defaultPrompt, optionsPart: clean);
      }
      return (prompt: decoded, optionsPart: clean);
    }

    if (queryIdx == 0) {
      return (prompt: defaultPrompt, optionsPart: clean.substring(1));
    }

    final rawBefore = clean.substring(0, queryIdx);
    final rawAfter = clean.substring(queryIdx + 1);
    final decBefore = safeDecodeUriComponent(rawBefore).trim();
    final looksLikeOptionsWithQuery = decBefore.contains('&&') ||
        (decBefore.contains(',') &&
            (safeDecodeUriComponent(rawAfter.split(RegExp(r'&&|,')).first)
                    .contains('=') ||
                rawAfter.contains('?') ||
                _asciiOptionListRegex.hasMatch(decBefore)));
    if (looksLikeOptionsWithQuery) {
      return (prompt: defaultPrompt, optionsPart: clean);
    }

    final prompt =
        (decBefore.isEmpty || decBefore.startsWith('{')) ? defaultPrompt : decBefore;
    return (prompt: prompt, optionsPart: rawAfter);
  }

  static String extractInteractionPrompt(
    String baseUrl, {
    required String defaultPrompt,
  }) {
    try {
      final trimmed = baseUrl.trim();
      if (trimmed.startsWith('select://')) {
        return splitSelectPromptAndOptions(trimmed, defaultPrompt: defaultPrompt)
            .prompt;
      }
      final isConfirm = trimmed.startsWith('confirm://');
      final clean = trimmed.replaceFirst(_interactionSchemeRegex, '').trim();
      if (clean.isEmpty || clean.startsWith('{')) return defaultPrompt;
      if (isConfirm) {
        final dec = safeDecodeUriComponent(clean).trim();
        return (dec.isEmpty || dec.startsWith('{')) ? defaultPrompt : dec;
      }
      final queryIdx = clean.indexOf('?');
      final promptPart = queryIdx != -1 ? clean.substring(0, queryIdx) : clean;
      final dec = safeDecodeUriComponent(promptPart).trim();
      if (dec.startsWith('{')) return defaultPrompt;
      return dec.isNotEmpty ? dec : defaultPrompt;
    } catch (_) {
      return defaultPrompt;
    }
  }

  static String extractInteractionDefaultValue(
    String baseUrl, {
    Map<String, dynamic>? extra,
  }) {
    if (extra != null) {
      final v = (extra['value'] ?? extra['defaultValue'])?.toString();
      if (v != null && v.isNotEmpty) return v;
    }
    try {
      final queryIdx = baseUrl.indexOf('?');
      if (queryIdx == -1) return '';
      return safeDecodeUriComponent(baseUrl.substring(queryIdx + 1)).trim();
    } catch (_) {
      return '';
    }
  }
}
