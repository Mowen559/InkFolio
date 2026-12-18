import 'dart:convert';

import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../../presentation/components/hiker_rich_text.dart';

/// 页面与子页面可读标题解析器 (PageTitleResolver)
///
/// 统一收口子页面/详情页标题的提取、富文本清洗与内部协议拦截，
/// 防止 `hiker://page/...`、Base64 参数或裸脚本路由直接暴露在顶栏。
class PageTitleResolver {
  static final RegExp _protocolPrefixRe = RegExp(
    r'^(?:hiker|https?|file|select|input|confirm|toast|web|x5|pics|code|rule):\/\/|^js:|^@lazyRule=|^@rule=',
    caseSensitive: false,
  );
  static final RegExp _trailingFlagRe = RegExp(r'#[A-Za-z0-9_]+#$');
  static final RegExp _opaqueTokenRe = RegExp(r'^[A-Za-z0-9_+/=-]{24,}$');
  static const Set<String> _ignoredFlags = {
    'immersivetheme',
    'nohistory',
    'noloading',
    'norecordhistory',
    'norefresh',
    'fulltheme',
    'immersive',
  };
  static const Set<String> _invalidLiteralTokens = {
    'false',
    'true',
    'null',
    'undefined',
    'nan',
  };
  static const Set<String> _genericContainerTitles = {
    '页面载入',
    '子页面',
    '详情页',
    '搜索',
    '全部',
  };

  /// 是否为泛化容器名或布尔/空值字面量（如 `hijackEl` 的 `pageTitle: isIndex && el.title` 产生的 `false`）
  static bool isGenericSeriesTitle(String? raw) {
    final clean = HikerRichText.getPlainText(raw ?? '').trim().toLowerCase();
    return clean.isEmpty ||
        _invalidLiteralTokens.contains(clean) ||
        _genericContainerTitles.contains(clean);
  }

  /// 判断字符串是否为不适合直接展示给用户的内部协议、脚本或长编码串
  static bool isOpaqueProtocolOrCode(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return false;
    if (_protocolPrefixRe.hasMatch(trimmed)) return true;
    if (trimmed.contains('??') || trimmed.contains('？？')) {
      final lower = trimmed.toLowerCase();
      if (lower.startsWith('hiker://') || lower.startsWith('http://') || lower.startsWith('https://')) {
        return true;
      }
    }
    if (!trimmed.contains(' ') && _opaqueTokenRe.hasMatch(trimmed)) {
      return true;
    }
    return false;
  }

  /// 清洗标题文本：去除富文本标签、尾部页面标志，并拦截协议串
  static String? sanitize(String? raw) {
    if (raw == null) return null;
    var text = HikerRichText.getPlainText(raw).trim();
    if (text.isEmpty) return null;
    while (_trailingFlagRe.hasMatch(text)) {
      text = text.replaceFirst(_trailingFlagRe, '').trim();
    }
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return null;
    if (_ignoredFlags.contains(text.toLowerCase())) return null;
    if (_invalidLiteralTokens.contains(text.toLowerCase())) return null;
    if (isOpaqueProtocolOrCode(text)) return null;
    return text;
  }

  /// 从路由 URL 中提取显式声明的 `?pageTitle=` 参数
  static String? extractFromTargetUrl(String? targetUrl) {
    if (targetUrl == null || targetUrl.trim().isEmpty) return null;
    final clean = targetUrl
        .replaceAll('？？', '?')
        .replaceAll('＆＆', '&')
        .replaceAll(RegExp(r'#[A-Za-z0-9_]+#'), '');
    final match = RegExp(r'[?&]pageTitle=([^&#]+)').firstMatch(clean);
    if (match == null) return null;
    final raw = match.group(1) ?? '';
    try {
      return sanitize(Uri.decodeComponent(raw));
    } catch (_) {
      return sanitize(raw);
    }
  }

  /// 从规则 `pages` 配置中反查子页面对应的可读中文 `name`
  static String? resolveFromRulePages(HikerRule? rule, String? subpagePath) {
    final rawPages = rule?.pages?.trim();
    final targetPath = subpagePath?.trim();
    if (rawPages == null || rawPages.isEmpty || targetPath == null || targetPath.isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(rawPages);
      if (decoded is! List) return null;
      for (final entry in decoded) {
        if (entry is! Map) continue;
        final path = entry['path']?.toString().trim() ?? '';
        if (path == targetPath) {
          return sanitize(entry['name']?.toString());
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  /// 多级可读标题解析：
  /// `extra['pageTitle']` -> `URL ?pageTitle=` -> `item.title` -> `rule.pages.name` -> `fallback` -> `rule.title` -> `defaultLabel`
  static String resolve({
    RuleItem? item,
    String? targetUrl,
    HikerRule? rule,
    String? subpagePath,
    String? fallback,
    String defaultLabel = '详情页',
  }) {
    final candidates = <String?>[
      sanitize(item?.extra['pageTitle']?.toString()),
      extractFromTargetUrl(targetUrl),
      sanitize(item?.title),
      resolveFromRulePages(rule, subpagePath),
    ];
    for (final c in candidates) {
      if (c != null) return c;
    }

    final cleanFallback = sanitize(fallback);
    final isBareShortCode = cleanFallback != null &&
        RegExp(r'^[A-Za-z0-9_-]{1,3}$').hasMatch(cleanFallback);
    final cleanRuleTitle = sanitize(rule?.title);

    if (cleanFallback != null && (!isBareShortCode || cleanRuleTitle == null)) {
      return cleanFallback;
    }
    if (cleanRuleTitle != null) return cleanRuleTitle;
    return defaultLabel;
  }

  /// 桌面端顶栏轻量面包屑格式化：`所属规则名 / 当前页标题`
  static String formatDesktopBreadcrumb({
    String? pageTitle,
    String? ruleTitle,
    String defaultLabel = '详情页',
  }) {
    final cleanRule = sanitize(ruleTitle);
    final cleanPage = sanitize(pageTitle) ?? cleanRule ?? defaultLabel;
    if (cleanRule == null || cleanRule == cleanPage || cleanPage.startsWith('$cleanRule /')) {
      return cleanPage;
    }
    return '$cleanRule / $cleanPage';
  }
}
