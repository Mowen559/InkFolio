import 'dart:collection';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// 人机验证弹窗注入脚本集：移动端指纹伪装、防 404 重定向守卫与 DOM 过盾探针
class CaptchaProbeScripts {
  CaptchaProbeScripts._();

  static UnmodifiableListView<UserScript> buildInitialScripts() {
    return UnmodifiableListView<UserScript>([
      UserScript(
        source: '''
          (function() {
            try {
              // 1. 全局移动端指纹伪装
              try { Object.defineProperty(navigator, 'platform', { get: function() { return 'Linux armv8l'; }, configurable: true }); } catch (_) {}
              try { Object.defineProperty(navigator, 'maxTouchPoints', { get: function() { return 5; }, configurable: true }); } catch (_) {}

              // 2. 防御与拦截前端 JS 主动跳转 404.html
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

  static const String domProbeJs = '''
    (function() {
      var t = document.title || '';
      var b = document.body ? (document.body.innerText || '') : '';
      var lowerT = t.toLowerCase();
      var lowerB = b.toLowerCase();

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

      var running = document.querySelector('#challenge-running') ||
                    document.querySelector('#cf-challenge-running') ||
                    document.querySelector('.cf-turnstile') ||
                    document.querySelector('iframe[src*="challenges.cloudflare.com"]');

      var isShield = lowerT.indexOf('just a moment') !== -1 ||
                     lowerT.indexOf('checking your browser') !== -1 ||
                     lowerB.indexOf('checking your browser') !== -1 ||
                     lowerB.indexOf('verify you are human') !== -1 ||
                     lowerB.indexOf('请完成安全验证') !== -1 ||
                     lowerB.indexOf('请完成滑动验证') !== -1;

      var isError = (is403 || is404 || is50x) && !running;
      var passed = (!isShield && !isError && b.length > 50 && !running);

      return {
        passed: passed,
        isShield: !!isShield,
        isError: isError,
        errorType: is403 ? '403' : (is404 ? '404' : (is50x ? '50x' : ''))
      };
    })()
  ''';
}
