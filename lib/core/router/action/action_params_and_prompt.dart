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

  static String extractInteractionPrompt(
    String baseUrl, {
    required String defaultPrompt,
  }) {
    try {
      final clean = baseUrl
          .replaceFirst(RegExp(r'^(?:input|select|confirm):\/\/'), '')
          .trim();
      if (clean.startsWith('{')) return defaultPrompt;
      final queryIdx = clean.indexOf('?');
      final promptPart = queryIdx != -1 ? clean.substring(0, queryIdx) : clean;
      String dec = promptPart;
      try {
        dec = Uri.decodeComponent(promptPart);
      } catch (_) {
        dec = promptPart;
      }
      dec = dec.trim();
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
      final valPart = baseUrl.substring(queryIdx + 1);
      String dec = valPart;
      try {
        dec = Uri.decodeComponent(valPart);
      } catch (_) {
        dec = valPart;
      }
      return dec.trim();
    } catch (_) {
      return '';
    }
  }
}
