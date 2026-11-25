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
              String targetUrl = shieldItem.extra['captchaUrl']?.toString() ?? detectedCaptchaUrl ?? '';
              if (targetUrl.isEmpty) {
                if (rule.url.startsWith('http')) {
                  targetUrl = rule.url;
                } else {
                  final reg = RegExp(r'https?://[^\s/$.?#].[^\s]*');
                  final match = reg.firstMatch(rule.sourceJson ?? '') ??
                      reg.firstMatch(rule.classUrl ?? '') ??
                      reg.firstMatch(rule.findRule ?? '');
                  if (match != null) targetUrl = match.group(0)!;
                }
              }
              HikerBrowserService.instance.openCaptchaModal(
                context,
                url: targetUrl,
                ruleTitle: rule.title,
                ua: rule.ua,
                onVerified: onVerified,
              );
            },
          ),
        ],
      ),
    );
  }
}
