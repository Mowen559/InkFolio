import 'package:flutter/material.dart';
import '../../../core/browser/hiker_browser_service.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import 'home_shield_banner.dart';

/// 首页安全验证码与 Cloudflare / WAF 盾拦截处理器
///
/// 专职负责安全过盾识别、防抖拦截与唤起内置人机验证沙箱模态窗。
class HomeCaptchaHandler {
  String? _lastPromptedCaptchaHost;
  int _lastPromptedCaptchaTime = 0;
  bool _isCaptchaPrompting = false;

  bool get isCaptchaPrompting => _isCaptchaPrompting;

  /// 检查并在需要时自动弹出人机验证过盾弹窗
  void checkAndAutoPromptCaptcha({
    required BuildContext context,
    required HikerRule targetRule,
    required List<RuleItem> items,
    required String? detectedCaptchaUrl,
    required bool isMounted,
    required VoidCallback onVerifiedRefresh,
  }) {
    if (_isCaptchaPrompting || !isMounted) return;

    final shieldItem = items.firstWhere(
      (it) =>
          it.extra['isCaptchaShield'] == true ||
          it.extra['captchaUrl'] != null ||
          RegExp(r'(?:点击过盾|人机验证|触发安全验证|5秒盾|过盾自愈)', caseSensitive: false)
              .hasMatch(it.title),
      orElse: () => RuleItem.empty(),
    );
    final hasShieldItem = shieldItem.title.isNotEmpty;
    final captchaTargetUrl = HomeShieldBanner.resolveCaptchaTargetUrl(
      shieldItem: hasShieldItem ? shieldItem : null,
      rule: hasShieldItem ? targetRule : null,
      detectedCaptchaUrl: detectedCaptchaUrl,
    );

    if (captchaTargetUrl.isEmpty) return;

    final uri = Uri.tryParse(captchaTargetUrl);
    final host = uri?.host.toLowerCase() ?? '';
    final now = DateTime.now().millisecondsSinceEpoch;

    // 防抖守卫：同一主机 15 秒内最多唤起一次，避免并发打扰
    if (host.isNotEmpty &&
        host == _lastPromptedCaptchaHost &&
        (now - _lastPromptedCaptchaTime < 15000)) {
      return;
    }

    _lastPromptedCaptchaHost = host;
    _lastPromptedCaptchaTime = now;
    _isCaptchaPrompting = true;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!isMounted) {
        _isCaptchaPrompting = false;
        return;
      }

      try {
        await HikerBrowserService.instance.openCaptchaModal(
          context,
          url: captchaTargetUrl,
          title: '源站安全人机验证',
          ruleTitle: targetRule.title,
          ua: HomeShieldBanner.resolveCaptchaUa(
            shieldItem: hasShieldItem ? shieldItem : null,
            rule: targetRule,
          ),
          onVerified: () {
            if (isMounted) {
              debugPrint('[HomeCaptchaHandler][${targetRule.title}] 验证通过，自动透明刷新当前视口');
              onVerifiedRefresh();
            }
          },
        );
      } finally {
        _isCaptchaPrompting = false;
      }
    });
  }

  void reset() {
    _lastPromptedCaptchaHost = null;
    _lastPromptedCaptchaTime = 0;
    _isCaptchaPrompting = false;
  }
}
