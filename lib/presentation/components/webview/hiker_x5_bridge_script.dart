import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../../core/engine/bridge/engine_filesystem_bridge.dart';
import '../../../core/engine/sandbox/hiker_dsl_builder.dart';
import '../../../core/player/local_media_proxy_service.dart';
import 'embedded_webview_scroll_support.dart';

/// 海阔视界 X5 WebView 桥接脚本资产与 UserScript 构建器
class HikerX5BridgeScript {
  HikerX5BridgeScript._();

  static const String _cleanScrollbarCss = '''
      * {
        scrollbar-width: none !important;
        -ms-overflow-style: none !important;
      }
      *::-webkit-scrollbar {
        display: none !important;
        width: 0 !important;
        height: 0 !important;
        background: transparent !important;
      }
      html, body {
        scrollbar-width: none !important;
        -ms-overflow-style: none !important;
        background-color: transparent !important;
        -webkit-tap-highlight-color: transparent !important;
      }
    ''';

  static String cleanScrollbarOnStopScript(bool isCard) {
    final overflowRule = isCard ? 'overflow: hidden !important;' : '';
    return '''
      (function() {
        var s = document.getElementById('__dc_clean_style');
        if (!s) {
          s = document.createElement('style');
          s.id = '__dc_clean_style';
          s.innerHTML = '::-webkit-scrollbar { display: none !important; width: 0 !important; height: 0 !important; } html, body { $overflowRule background-color: transparent !important; }';
          document.head ? document.head.appendChild(s) : document.documentElement.appendChild(s);
        }
      })();
    ''';
  }

  /// 页面加载完成后执行：隐藏滚动条并轻唤醒首屏可视区（1.6x 视口内）的 data-original / data-src 懒加载海报
  static String onLoadStopSetupScript(bool isCard) {
    return '''
      ${cleanScrollbarOnStopScript(isCard)}
      (function() {
        try {
          var attrs = ['data-original', 'data-src', 'data-lazy-src', 'data-echo', 'data-url'];
          var imgs = document.querySelectorAll('img');
          var vh = (window.innerHeight || 800) * 1.6;
          var placeholderReg = /(?:blank|loading|lazy|grey|gray|default|placeholder|spacer)\\.(?:gif|png|jpe?g|webp|svg)/i;
          for (var i = 0; i < imgs.length; i++) {
            var img = imgs[i];
            var cur = (img.getAttribute('src') || '').trim();
            var isPlaceholder = !cur || cur.indexOf('data:image/') === 0 || placeholderReg.test(cur);
            if (!isPlaceholder) continue;
            var rect = img.getBoundingClientRect ? img.getBoundingClientRect() : null;
            if (rect && rect.top > vh) continue;
            for (var a = 0; a < attrs.length; a++) {
              var realUrl = (img.getAttribute(attrs[a]) || '').trim();
              if (realUrl && realUrl.indexOf('data:image/') !== 0) {
                if (realUrl.indexOf('//') === 0) realUrl = location.protocol + realUrl;
                img.setAttribute('src', realUrl);
                break;
              }
            }
          }
          window.dispatchEvent(new Event('scroll'));
          window.dispatchEvent(new Event('resize'));
        } catch(_) {}
      })();
    ''';
  }

  static const String scrollHeightProbeScript = '''
    (function() {
      try {
        var b = document.body, h = document.documentElement;
        return Math.max(b ? b.scrollHeight : 0, h ? h.scrollHeight : 0);
      } catch(_) { return 0; }
    })();
  ''';

  static String wrapExtraJs(String extraJs) => '''
    (function() {
      try {
        $extraJs
      } catch(e) {
        console.error('[HikerExtraJs] 执行异常: ' + e);
      }
    })();
  ''';

  /// 构建在 AT_DOCUMENT_START 阶段注入的海阔原生桥接与主题 DSL 垫片
  static String buildBridgeEnvironmentScript(
    String rawUrl, {
    String? ruleTitle,
  }) {
    final trimmedUrl = rawUrl.trim();
    final qIndex = trimmedUrl.indexOf('?');
    final injectedSearch = qIndex != -1 ? trimmedUrl.substring(qIndex) : '';
    final rootFile = EngineFileSystemBridge.resolveHikerFile('hiker://files/');
    var localHikerFilesUri = rootFile != null ? Uri.file(rootFile.path).toString() : '';
    if (localHikerFilesUri.isNotEmpty && !localHikerFilesUri.endsWith('/')) {
      localHikerFilesUri += '/';
    }
    final isPc = Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    final dslShim = HikerDslBuilder.getJsDslShim();

    final safeSearchJson = jsonEncode(injectedSearch);
    final safeFilesUriJson = jsonEncode(localHikerFilesUri);
    final syncPort = LocalMediaProxyService.instance.port;
    final safeSyncEndpointJson = jsonEncode(
      syncPort > 0 ? 'http://127.0.0.1:$syncPort/__hiker_sync' : '',
    );
    final safeRuleTitleJson = jsonEncode(ruleTitle ?? '');
    final safeRawUrlJson = jsonEncode(trimmedUrl);

    final themeSource = '''
(function(global) {
  function request(url, param) {
    if (!param) return (global.fy_bridge_app ? global.fy_bridge_app.fetch(url) : '');
    return (global.fy_bridge_app ? global.fy_bridge_app.fetch(url, JSON.stringify(param)) : '');
  }
  global.request00 = request;
  if (!global.request) global.request = request;

  function log() {
    console.log.apply(console, arguments);
  }
  global.log = log;

  function hexify(color) {
    var values = String(color || '')
      .replace(/rgba?\\(/, '')
      .replace(/\\)/, '')
      .replace(/[\\s+]/g, '')
      .split(',');
    var a = parseFloat(values[3] || 1),
        r = Math.floor(a * parseInt(values[0]) + (1 - a) * 255),
        g = Math.floor(a * parseInt(values[1]) + (1 - a) * 255),
        b = Math.floor(a * parseInt(values[2]) + (1 - a) * 255);
    return '#' +
      ('0' + r.toString(16)).slice(-2) +
      ('0' + g.toString(16)).slice(-2) +
      ('0' + b.toString(16)).slice(-2);
  }
  global.hexify = hexify;

  var __hadExternalDollar = (typeof global['\$'] !== 'undefined' && global['\$'] && !global['\$'].__isHikerDollar);
  var __extDollar = __hadExternalDollar ? global['\$'] : undefined;
  $dslShim
  if (global['\$\$\$'] && typeof global['\$\$\$'] === 'function') {
    global['\$\$\$'].__isHikerDollar = true;
  }
  if (global['\$'] && typeof global['\$'] === 'function' && global['\$'] !== __extDollar) {
    global['\$'].__isHikerDollar = true;
  }
  if (__hadExternalDollar) {
    global['\$'] = __extDollar;
  }
})(window);
''';
    final safeThemeJson = jsonEncode(themeSource);

    return '''
    (function(window) {
      window.addEventListener('error', function(e) {
        console.error('[HikerEmbeddedWebview][JSError] ' + (e.message || e) + ' at ' + (e.filename || '') + ':' + (e.lineno || ''));
      });

      var fallbackSearch = $safeSearchJson;
      if (fallbackSearch && (!window.location.search || window.location.search.length <= 1)) {
        try {
          var OrigURLSearchParams = window.URLSearchParams;
          window.URLSearchParams = function(s) {
            return new OrigURLSearchParams((s !== undefined && s !== null && s !== '') ? s : fallbackSearch);
          };
        } catch (_) {}
      }

      var rootFilesUri = $safeFilesUriJson;
      var syncEndpoint = $safeSyncEndpointJson;
      var currentRuleTitle = $safeRuleTitleJson;
      var currentPageUrl = $safeRawUrlJson;
      var isPcPlatform = ${isPc ? 'true' : 'false'};

      function _syncBridgeCall(payload) {
        if (!syncEndpoint) return null;
        try {
          var req = Object.assign({ ruleTitle: currentRuleTitle, currentUrl: currentPageUrl }, payload || {});
          var xhr = new XMLHttpRequest();
          xhr.open('POST', syncEndpoint, false);
          xhr.setRequestHeader('Content-Type', 'text/plain;charset=UTF-8');
          xhr.send(JSON.stringify(req));
          if (xhr.status === 200 && xhr.responseText) {
            var parsed = JSON.parse(xhr.responseText);
            if (parsed && parsed.ok) return String(parsed.value === undefined || parsed.value === null ? '' : parsed.value);
          } else {
            console.error('[HikerSyncBridgeError] status=' + xhr.status + ' action=' + (req.action || ''));
          }
        } catch (e) {
          console.error('[HikerSyncBridgeError]', (e && e.message) ? e.message : String(e));
        }
        return null;
      }

      function _callHandler(name) {
        var args = Array.prototype.slice.call(arguments, 1);
        try {
          if (window.flutter_inappwebview && typeof window.flutter_inappwebview.callHandler === 'function') {
            return window.flutter_inappwebview.callHandler.apply(window.flutter_inappwebview, [name].concat(args));
          }
        } catch (_) {}
        return Promise.resolve('');
      }

      var fba = window.fy_bridge_app || {};
      fba.__initialized = true;
      fba.isPc = function() { return isPcPlatform ? 'true' : 'false'; };
      fba.base64Encode = function(s) {
        try { return btoa(unescape(encodeURIComponent(String(s || '')))); }
        catch (_) { try { return btoa(String(s || '')); } catch (e) { return ''; } }
      };
      fba.base64Decode = function(s) {
        try { return decodeURIComponent(escape(atob(String(s || '')))); }
        catch (_) { try { return atob(String(s || '')); } catch (e) { return ''; } }
      };
      fba.parseLazyRule = function(ruleStr, inputOverride) {
        if (!ruleStr) return '';
        var s = String(ruleStr);
        if (s.indexOf('getPath') !== -1 && (s.indexOf('hiker://files/') !== -1 || s.indexOf('hiker://files') !== -1)) {
          return rootFilesUri;
        }
        var syncRes = _syncBridgeCall({ action: 'parseLazyRule', ruleStr: s, input: inputOverride ? String(inputOverride) : '' });
        if (syncRes !== null) return syncRes;
        try { _callHandler('hikerBridgeParseLazyRule', s); } catch (_) {}
        return '';
      };
      fba.parseLazyRuleAsync = function(arg1, arg2, arg3) {
        var inputOverride = arguments.length >= 3 ? String(arg1 || '') : '';
        var ruleStr = arguments.length >= 3 ? String(arg2 || '') : String(arg1 || '');
        var cbName = arguments.length >= 3 ? arg3 : arg2;
        _callHandler('hikerBridgeParseLazyRule', ruleStr, inputOverride).then(function(res) {
          var out = (res === undefined || res === null) ? '' : String(res);
          if (typeof cbName === 'function') {
            cbName(out);
          } else if (typeof cbName === 'string' && cbName) {
            if (typeof window[cbName] === 'function') {
              window[cbName](out);
            } else {
              try { new Function('input', cbName)(out); } catch (_) {}
            }
          }
        }).catch(function(err) {
          console.error('[fba.parseLazyRuleAsync error]', err);
        });
      };
      fba.fetch = function(url, params) {
        var u = String(url || '');
        var syncRes = _syncBridgeCall({ action: 'fetch', url: u, params: params || null });
        if (syncRes !== null) return syncRes;
        try {
          if (u.indexOf('hiker://files/') === 0) {
            u = rootFilesUri + u.substring('hiker://files/'.length);
          }
          var xhr = new XMLHttpRequest();
          xhr.open('GET', u, false);
          xhr.send(null);
          if (xhr.status === 200 || xhr.status === 0) return xhr.responseText;
        } catch (_) {}
        return '';
      };
      fba.readFile = function(path) {
        var syncRes = _syncBridgeCall({ action: 'readFile', path: String(path || '') });
        if (syncRes !== null) return syncRes;
        return '';
      };
      fba.fileExist = function(path) {
        var syncRes = _syncBridgeCall({ action: 'fileExist', path: String(path || '') });
        if (syncRes !== null) return syncRes === 'true';
        return false;
      };
      fba.getVar = function(k, def) {
        var keyStr = String(k || '');
        if (window.__hiker_vars && window.__hiker_vars[keyStr] !== undefined) return window.__hiker_vars[keyStr];
        var syncRes = _syncBridgeCall({ action: 'getVar', key: keyStr, def: String(def || '') });
        if (syncRes !== null) return syncRes;
        _callHandler('hikerBridgeGetVar', keyStr, String(def || ''));
        return def || '';
      };
      fba.getMyVar = fba.getVar;
      fba.putVar = function(k, v) {
        var keyStr = String(k || '');
        var valStr = String(v !== undefined && v !== null ? v : '');
        if (!window.__hiker_vars) window.__hiker_vars = {};
        window.__hiker_vars[keyStr] = valStr;
        _callHandler('hikerBridgePutVar', keyStr, valStr);
      };
      fba.putMyVar = fba.putVar;
      fba.clearVar = function(k) {
        if (window.__hiker_vars) delete window.__hiker_vars[k];
        _callHandler('hikerBridgeClearVar', String(k || ''));
      };
      fba.clearMyVar = fba.clearVar;
      fba.writeFile = function(path, content) {
        var str = (content === null || content === undefined) ? '' : ((typeof content === 'object') ? JSON.stringify(content) : String(content));
        _callHandler('hikerBridgeWriteFile', String(path || ''), str);
      };
      fba.toast = function(msg) { _callHandler('hikerBridgeToast', String(msg || '')); };
      fba.back = function(refresh) { _callHandler('hikerBridgeBack', refresh !== false); };
      fba.refreshPage = function(toTop) {
        try { location.reload(); } catch (_) {}
      };
      fba.log = function(msg) {
        console.log('[fy_bridge_app]', msg);
        _callHandler('hikerBridgeLog', String(msg || ''));
      };
      fba.refreshX5WebView = function(url) { _callHandler('hikerBridgeX5Action', 'refreshUrl', String(url || '')); };
      fba.refreshX5Desc = function(desc) { _callHandler('hikerBridgeX5Action', 'refreshDesc', String(desc || '')); };
      fba.open = function(jsonStr) {
        var str = (jsonStr === null || jsonStr === undefined) ? '{}' : ((typeof jsonStr === 'object') ? JSON.stringify(jsonStr) : String(jsonStr));
        _callHandler('hikerBridgeOpenSubpage', str);
        return true;
      };
      fba.showPic = function(pic) {
        _callHandler('hikerBridgeShowPic', String(pic || ''));
        return true;
      };
      fba.getCookie = function() {
        var raw = String(document.cookie || '');
        var nativeCk = String(window.__dcNativeCookie || '');
        if (!nativeCk) return raw;
        if (!raw) return nativeCk;
        return nativeCk + '; ' + raw;
      };
      fba.playVideos = function(playlistJson) {
        var str = (playlistJson === null || playlistJson === undefined) ? '[]' : ((typeof playlistJson === 'object') ? JSON.stringify(playlistJson) : String(playlistJson));
        _callHandler('hikerBridgePlayVideos', str);
        return true;
      };

      var internalThemeJs = $safeThemeJson;
      fba.getInternalJs = function() { return internalThemeJs; };

      window.fy_bridge_app = fba;
      window.fba = fba;
      if (!window.back) window.back = fba.back;
      if (!window.refreshPage) window.refreshPage = fba.refreshPage;

      try { new Function(internalThemeJs)(); }
      catch(e) { console.error('[HikerThemeJs Pre-Eval Error]', e); }
    })(window);
    ''';
  }

  /// 生成 WebView 初始 AT_DOCUMENT_START 脚本集合
  static UnmodifiableListView<UserScript> buildInitialUserScripts({
    required String rawUrl,
    Map<String, dynamic>? extra,
    bool isCompactCard = false,
    String? ruleTitle,
  }) {
    final scripts = <UserScript>[
      UserScript(
        source: '''
        (function() {
          var css = `$_cleanScrollbarCss`;
          function injectCleanStyle() {
            var s = document.getElementById('__dc_clean_style');
            if (!s) {
              s = document.createElement('style');
              s.id = '__dc_clean_style';
              s.innerHTML = css;
              (document.head || document.documentElement).appendChild(s);
            }
          }
          injectCleanStyle();
          if (document.readyState === 'loading') {
            document.addEventListener('DOMContentLoaded', injectCleanStyle);
          }
        })();
        ''',
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
      ),
      UserScript(
        source: buildBridgeEnvironmentScript(rawUrl, ruleTitle: ruleTitle),
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
      ),
      if (EmbeddedWebviewScrollSupport.shouldInjectDesktopTouchDrag(isCompactCard: isCompactCard))
        UserScript(
          source: EmbeddedWebviewScrollSupport.desktopTouchDragScript,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
    ];

    final preInject = extra?['jsLoadingInject']?.toString().trim();
    if (preInject != null && preInject.isNotEmpty) {
      scripts.add(
        UserScript(
          source: preInject,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
      );
    }
    return UnmodifiableListView<UserScript>(scripts);
  }
}
