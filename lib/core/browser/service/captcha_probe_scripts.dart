import 'dart:collection';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// 人机验证弹窗注入脚本与过盾状态机探针（禁止将预挑战 Cookie 如 `__cf_bm` 误判为通关凭证）
class CaptchaProbeScripts {
  CaptchaProbeScripts._();

  /// 无盾页面 DOM 放行最短驻留时长（避免异步 Turnstile / 雷池 / 宝塔 JS 尚未挂载就提前关闭）
  static const int minDomOnlyDwellMs = 1500;

  static const Set<String> _clearanceCookieTokens = {
    'cf_clearance',
    'verify_back_url',
    'captcha_login_sign',
  };

  static bool isClearanceCookieName(String name) {
    final lower = name.trim().toLowerCase();
    if (lower.isEmpty || lower == '__cf_bm') return false;
    return _clearanceCookieTokens.any((tok) => lower == tok || lower.contains(tok));
  }

  static UnmodifiableListView<UserScript> buildInitialScripts() {
    return UnmodifiableListView<UserScript>([
      UserScript(
        source: r'''
          (function() {
            try {
              try { Object.defineProperty(navigator, 'platform', { get: function() { return 'Linux armv8l'; }, configurable: true }); } catch (_) {}
              try { Object.defineProperty(navigator, 'maxTouchPoints', { get: function() { return 5; }, configurable: true }); } catch (_) {}

              var isBadRedirect = function(u) {
                if (!u) return false;
                var s = String(u).toLowerCase();
                return s.indexOf('404.html') !== -1 || s.indexOf('/404') !== -1 || s.indexOf('403.html') !== -1;
              };
              var rawReplace = window.location.replace;
              var rawAssign = window.location.assign;
              window.location.replace = function(u) {
                if (isBadRedirect(u)) {
                  console.warn('[ShieldGuard] 拦截恶意 404 重定向:', u);
                  return;
                }
                return rawReplace.apply(window.location, arguments);
              };
              window.location.assign = function(u) {
                if (isBadRedirect(u)) {
                  console.warn('[ShieldGuard] 拦截恶意 404 重定向:', u);
                  return;
                }
                return rawAssign.apply(window.location, arguments);
              };
            } catch (e) {}
          })();
        ''',
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
      ),
    ]);
  }

  static const String domProbeJs = r'''
    (function() {
      var t = document.title || '';
      var b = document.body ? (document.body.innerText || '') : '';
      var lowerT = t.toLowerCase();
      var lowerB = b.toLowerCase();
      var readyState = document.readyState || 'loading';

      var is403 = lowerT.indexOf('403 forbidden') !== -1 ||
                  lowerB.indexOf('403 forbidden') !== -1 ||
                  lowerT.trim() === '403' ||
                  (lowerT.indexOf('403') !== -1 && lowerB.indexOf('nginx') !== -1);

      var is404 = lowerT.indexOf('404 not found') !== -1 ||
                  lowerB.indexOf('404 not found') !== -1 ||
                  lowerT.trim() === '404' ||
                  (lowerT.indexOf('404') !== -1 && (lowerB.indexOf('nginx') !== -1 || lowerB.indexOf('cloudflare') !== -1));

      var is50x = lowerT.indexOf('502 bad gateway') !== -1 ||
                  lowerT.indexOf('521 web server') !== -1 ||
                  lowerB.indexOf('bad gateway') !== -1 ||
                  lowerB.indexOf('web server is down') !== -1;

      var running = !!(
        document.querySelector('#challenge-running') ||
        document.querySelector('#cf-challenge-running') ||
        document.querySelector('#challenge-form') ||
        document.querySelector('#challenge-stage') ||
        document.querySelector('.cf-turnstile') ||
        document.querySelector('iframe[src*="challenges.cloudflare.com"]') ||
        document.querySelector('iframe[src*="turnstile"]') ||
        document.querySelector('iframe[src*="captcha"]') ||
        document.querySelector('input.mac_verify') ||
        document.querySelector('input[name="verify"]') ||
        document.querySelector('form[action*="captcha"]') ||
        document.querySelector('form[action*="verify"]') ||
        document.querySelector('#nc_1_wrapper') ||
        document.querySelector('.geetest_holder') ||
        document.querySelector('.geetest_widget')
      );

      var shieldTerms = [
        'just a moment', 'checking your browser', 'checking if the site connection is secure',
        'attention required', 'one more step', 'verify you are human', 'enable javascript and cookies',
        '正在验证您是否是真人', '这可能需要几秒钟时间', '性能与安全服务', '正在验证',
        'ddos-guard', 'safeline', '人机验证', '系统安全验证', '安全验证', '安全检测',
        '滑动验证', '拖动滑块', '请输入验证码', '输入验证码', '访问此数据需要输入验证码',
        '请完成安全验证', '请完成滑动验证', '点击按钮', '点击验证', '长亭', '雷池', '宝塔', '防火墙拦截'
      ];
      var isShield = false;
      for (var i = 0; i < shieldTerms.length; i++) {
        if (lowerT.indexOf(shieldTerms[i]) !== -1 || lowerB.indexOf(shieldTerms[i]) !== -1) {
          isShield = true;
          break;
        }
      }

      var isError = (is403 || is404 || is50x) && !running && !isShield;
      var passed = (readyState === 'complete' && !isShield && !isError && !running && b.trim().length > 80);

      return {
        passed: passed,
        isShield: isShield,
        running: running,
        readyState: readyState,
        isError: isError,
        errorType: is403 ? '403' : (is404 ? '404' : (is50x ? '50x' : ''))
      };
    })()
  ''';

  /// 从活跃 WebView 控制器抓取 Cookie 名称与原生 Cookie 串（支持 Windows active WebView 与 DOM 双源合并）
  static Future<({Set<String> names, String domCookie})> readControllerCookies(
    InAppWebViewController controller,
    WebUri uri,
  ) async {
    final names = <String>{};
    String domCookie = '';
    try {
      final res = await controller.evaluateJavascript(source: 'document.cookie || ""');
      domCookie = res?.toString() ?? '';
      for (final seg in domCookie.split(';')) {
        final eq = seg.indexOf('=');
        if (eq > 0) {
          final k = seg.substring(0, eq).trim();
          if (k.isNotEmpty) names.add(k);
        }
      }
    } catch (_) {}

    try {
      final nativeCookies = await CookieManager.instance().getCookies(url: uri);
      for (final c in nativeCookies) {
        if (c.name.isNotEmpty) names.add(c.name);
      }
    } catch (e) {
      debugPrint('[CaptchaProbeScripts] CookieManager 读取失败（已保留 DOM 回退）: $e');
    }
    return (names: names, domCookie: domCookie);
  }

  /// 执行过盾探针探测并输出结构化放行判定
  static Future<({bool passed, String? blockedError})> probeController(
    InAppWebViewController controller, {
    required Set<String> initialCookieNames,
    required int elapsedSinceLoadMs,
    String? currentBlockedError,
  }) async {
    try {
      final currUri = await controller.getUrl();
      if (currUri == null) return (passed: false, blockedError: currentBlockedError);

      final cookieSnapshot = await readControllerCookies(controller, currUri);
      final pageTitle = await controller.getTitle() ?? '';
      Map<String, dynamic> domState = {};
      try {
        final evalRes = await controller.evaluateJavascript(source: domProbeJs);
        if (evalRes is Map) {
          domState = evalRes.map((k, v) => MapEntry(k.toString(), v));
        }
      } catch (_) {}

      return evaluateClearanceVerdict(
        domState: domState,
        cookieNames: cookieSnapshot.names,
        initialCookieNames: initialCookieNames,
        currentUrl: currUri.toString(),
        pageTitle: pageTitle,
        elapsedSinceLoadMs: elapsedSinceLoadMs,
        currentBlockedError: currentBlockedError,
      );
    } catch (_) {
      return (passed: false, blockedError: currentBlockedError);
    }
  }

  /// 纯状态机放行判定（可独立单测，避免预挑战 Cookie / HTTP 403 盾页触发误锁或误关）
  static ({bool passed, String? blockedError}) evaluateClearanceVerdict({
    required Map<String, dynamic> domState,
    required Set<String> cookieNames,
    required Set<String> initialCookieNames,
    required String currentUrl,
    required String pageTitle,
    required int elapsedSinceLoadMs,
    String? currentBlockedError,
  }) {
    final lowerTitle = pageTitle.toLowerCase();
    final lowerUrl = currentUrl.toLowerCase();
    final isStillTitle = lowerTitle.contains('just a moment') ||
        lowerTitle.contains('checking your browser') ||
        lowerTitle.contains('attention required') ||
        pageTitle.contains('请稍候') ||
        pageTitle.contains('正在验证') ||
        pageTitle.contains('系统安全验证') ||
        pageTitle.contains('人机验证') ||
        pageTitle.contains('安全验证');
    final isVerifyUrl = lowerUrl.contains('/cdn-cgi/challenge') ||
        lowerUrl.contains('captcha') ||
        lowerUrl.contains('verify');

    // Cloudflare/WAF 挑战页常返回 HTTP 403：只要检测到盾牌特征或正在验证，必须清除 403 误判继续等待
    if (domState['isShield'] == true || domState['running'] == true || isStillTitle) {
      return (passed: false, blockedError: null);
    }

    final isError = domState['isError'] == true;
    final errType = domState['errorType']?.toString() ?? '';
    if (isError && errType.isNotEmpty) {
      return (passed: false, blockedError: errType);
    }

    final readyState = domState['readyState']?.toString() ?? '';
    if (readyState != 'complete') {
      return (passed: false, blockedError: null);
    }

    final newlyAddedCookies = cookieNames.difference(initialCookieNames);
    final hasNewClearanceCookie = newlyAddedCookies.any(isClearanceCookieName);
    if (hasNewClearanceCookie && !isVerifyUrl) {
      return (passed: true, blockedError: null);
    }

    final domPassed = domState['passed'] == true;
    if (domPassed && !isVerifyUrl && elapsedSinceLoadMs >= minDomOnlyDwellMs) {
      return (passed: true, blockedError: null);
    }

    if (currentBlockedError != null &&
        currentBlockedError.isNotEmpty &&
        elapsedSinceLoadMs >= 800) {
      return (passed: false, blockedError: currentBlockedError);
    }

    return (passed: false, blockedError: null);
  }
}
