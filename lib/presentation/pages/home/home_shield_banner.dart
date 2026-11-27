import 'package:flutter/material.dart';
import '../../../core/browser/hiker_browser_service.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';

/// 安全风控过盾与人机验证智能横幅 (HomeShieldBanner)
class HomeShieldBanner extends StatelessWidget {
  final List<RuleItem> items;
  final HikerRule? currentRule;
  final String? detectedCaptchaUrl;
  final VoidCallback onVerified;

  const HomeShieldBanner({
    super.key,
    required this.items,
    required this.currentRule,
    this.detectedCaptchaUrl,
    required this.onVerified,
  });

  static final RegExp _shieldRegex = RegExp(
    r'(?:Cookie失效|安全验证|重新验证|首次使用.*验证|拖动滑块|人机验证)',
    caseSensitive: false,
  );

  static bool _isShieldTitle(RuleItem it) {
    if (it.title.contains('已开启') || it.title.contains('已关闭') || it.title.contains('开关')) {
      return false;
    }
    return _shieldRegex.hasMatch(it.title);
  }

  static final RegExp _httpUrlRegex = RegExp(r'''https?://[^\s"'`<>()\\,;]+''');

  static bool _isDependencyOrScriptUrl(String url) {
    final lower = url.toLowerCase();
    return lower.endsWith('.js') ||
        lower.contains('.js?') ||
        lower.contains('gitcode.com') ||
        lower.contains('github.com') ||
        lower.contains('githubusercontent.com') ||
        lower.contains('gitee.com') ||
        lower.contains('ghproxy');
  }

  static String? _extractFirstHttpUrl(String? raw, {bool skipDependencies = true}) {
    if (raw == null || raw.trim().isEmpty) return null;
    final matches = _httpUrlRegex.allMatches(raw);
    String? fallback;
    for (final m in matches) {
      final candidate = m.group(0)?.trim() ?? '';
      if (candidate.isEmpty) continue;
      fallback ??= candidate;
      if (!skipDependencies || !_isDependencyOrScriptUrl(candidate)) {
        return candidate;
      }
    }
    return skipDependencies ? null : fallback;
  }

  /// 统一解析人机验证目标地址：优先使用显式 captchaUrl / 拦截 URL / 盾牌条目内嵌站点地址，最后再回退规则元数据
  static String resolveCaptchaTargetUrl({
    RuleItem? shieldItem,
    HikerRule? rule,
    String? detectedCaptchaUrl,
  }) {
    final explicit = shieldItem?.extra['captchaUrl']?.toString().trim() ?? '';
    if (explicit.startsWith('http')) return explicit;

    final detected = detectedCaptchaUrl?.trim() ?? '';
    if (detected.startsWith('http')) return detected;

    final itemUrl = shieldItem?.url?.trim() ?? '';
    if (itemUrl.startsWith('http')) return itemUrl;

    final embeddedInItem = _extractFirstHttpUrl(itemUrl);
    if (embeddedInItem != null) return embeddedInItem;

    if (rule != null) {
      if (rule.url.trim().startsWith('http')) return rule.url.trim();
      for (final field in [rule.classUrl, rule.findRule, rule.sourceJson]) {
        final candidate = _extractFirstHttpUrl(field);
        if (candidate != null) return candidate;
      }
      for (final field in [rule.classUrl, rule.findRule, rule.sourceJson]) {
        final fallback = _extractFirstHttpUrl(field, skipDependencies: false);
        if (fallback != null) return fallback;
      }
    }
    return '';
  }

  /// 解析验证页首选 UA（优先取盾牌条目 extra.ua，其次规则自身 ua）
  static String? resolveCaptchaUa({RuleItem? shieldItem, HikerRule? rule}) {
    final extraUa = shieldItem?.extra['ua']?.toString().trim() ?? '';
    if (extraUa.isNotEmpty) return extraUa;
    final ruleUa = rule?.ua?.trim() ?? '';
    return ruleUa.isNotEmpty ? ruleUa : null;
  }

  /// 判断当前条目集合是否需要展示过盾横幅
  static bool shouldShow(List<RuleItem> items, {HikerRule? currentRule}) {
    if (items.isEmpty) return false;
    if (currentRule?.type == 'tool' ||
        currentRule?.group == '元模板' ||
        currentRule?.title.contains('模板') == true) {
      return false;
    }
    final hasMediaCards = items.any((it) =>
        it.colType.name.startsWith('movie') ||
        it.colType.name.startsWith('card') ||
        it.colType.name.startsWith('pic'));
    if (hasMediaCards) return false;

    return items.any(_isShieldTitle);
  }

  @override
  Widget build(BuildContext context) {
    if (!shouldShow(items, currentRule: currentRule)) return const SizedBox.shrink();

    final matchIdx = items.indexWhere(_isShieldTitle);
    if (matchIdx < 0) return const SizedBox.shrink();
    final shieldItem = items[matchIdx];

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      margin: const EdgeInsets.fromLTRB(14, 6, 14, 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.amber.withOpacity(isDark ? 0.15 : 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.amber.withOpacity(0.35)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.amber.withOpacity(0.2),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.security_rounded, color: Colors.amber, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  shieldItem.title.replaceAll(RegExp(r'^[❌⚠️🔄\s]+'), ''),
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '目标站点可能开启了安全身份防爬验证，请点击右侧按钮验证',
                  style: TextStyle(fontSize: 11, color: theme.hintColor),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: theme.colorScheme.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              visualDensity: VisualDensity.compact,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            icon: const Icon(Icons.verified_user_rounded, size: 14),
            label: const Text('过盾验证', style: TextStyle(fontSize: 11.5)),
            onPressed: () {
              final rule = currentRule;
              if (rule == null) return;
              final targetUrl = resolveCaptchaTargetUrl(
                shieldItem: shieldItem,
                rule: rule,
                detectedCaptchaUrl: detectedCaptchaUrl,
              );
              if (targetUrl.isEmpty) return;
              HikerBrowserService.instance.openCaptchaModal(
                context,
                url: targetUrl,
                ruleTitle: rule.title,
                ua: resolveCaptchaUa(shieldItem: shieldItem, rule: rule),
                onVerified: onVerified,
              );
            },
          ),
        ],
      ),
    );
  }
}
