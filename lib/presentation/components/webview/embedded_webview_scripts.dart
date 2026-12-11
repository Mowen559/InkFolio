/// 内嵌 WebView 页面端 JS 注入脚本资产
///
/// 包含：
/// 1. `window.fy_bridge_app` / `window.fba` 全量原生桥接适配层；
/// 2. 轻量 XHR / Fetch 实时媒体流嗅探 Hook（捕获 SPA 异步流地址并回传宿主）；
/// 3. 规则自定义 `extra.js` 安全隔离包装器。
class EmbeddedWebviewScripts {
  EmbeddedWebviewScripts._();

  static const String bridgeAndSniffHook = r'''
    (function() {
      if (!window.fy_bridge_app || !window.fy_bridge_app.__v2) {
        var call = function(name) {
          var args = Array.prototype.slice.call(arguments, 1);
          try {
            if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
              return window.flutter_inappwebview.callHandler.apply(window.flutter_inappwebview, [name].concat(args));
            }
          } catch(_) {}
          return null;
        };
        var stringify = function(v) {
          if (v === null || v === undefined) return '';
          return (typeof v === 'object') ? JSON.stringify(v) : String(v);
        };
        var mergeCookies = function(a, b) {
          var map = {};
          var order = [];
          var ingest = function(raw) {
            if (!raw) return;
            var parts = String(raw).split(';');
            for (var i = 0; i < parts.length; i++) {
              var seg = parts[i].trim();
              var eq = seg.indexOf('=');
              if (eq > 0) {
                var k = seg.substring(0, eq).trim();
                var v = seg.substring(eq + 1).trim();
                if (!Object.prototype.hasOwnProperty.call(map, k)) order.push(k);
                map[k] = v;
              }
            }
          };
          ingest(a);
          ingest(b);
          return order.map(function(k) { return k + '=' + map[k]; }).join('; ');
        };
        var bridge = window.fy_bridge_app || {};
        bridge.__initialized = true;
        bridge.__v2 = true;
        bridge.writeFile = bridge.writeFile || function(path, content) {
          return call('hikerBridgeWriteFile', String(path || ''), stringify(content));
        };
        bridge.readFile = bridge.readFile || function(path) {
          return call('hikerBridgeReadFile', String(path || '')) || '';
        };
        bridge.fileExist = bridge.fileExist || function(path) {
          return call('hikerBridgeFileExist', String(path || '')) || false;
        };
        bridge.deleteFile = bridge.deleteFile || function(path) {
          return call('hikerBridgeDeleteFile', String(path || '')) || false;
        };
        bridge.toast = bridge.toast || function(msg) { call('hikerBridgeToast', String(msg || '')); };
        bridge.copy = bridge.copy || function(text) { call('hikerBridgeCopy', String(text || '')); };
        bridge.back = function(refresh) { call('hikerBridgeBack', refresh !== false); };
        bridge.refreshPage = function() { call('hikerBridgeBack', true); };
        bridge.refreshX5WebView = bridge.refreshX5WebView || function(url) { call('hikerBridgeRefreshWebView', String(url || '')); };
        bridge.putVar = function(k, v) { call('hikerBridgePutVar', String(k || ''), stringify(v)); };
        bridge.putMyVar = function(k, v) { call('hikerBridgePutVar', String(k || ''), stringify(v)); };
        bridge.getVar = bridge.getVar || function(k, def) {
          return call('hikerBridgeGetVar', String(k || ''), String(def === undefined ? '' : def)) || (def || '');
        };
        bridge.getMyVar = bridge.getMyVar || function(k, def) {
          return call('hikerBridgeGetVar', String(k || ''), String(def === undefined ? '' : def)) || (def || '');
        };
        bridge.clearVar = bridge.clearVar || function(k) { call('hikerBridgeClearVar', String(k || '')); };
        bridge.clearMyVar = bridge.clearMyVar || function(k) { call('hikerBridgeClearVar', String(k || '')); };
        bridge.openMedia = bridge.openMedia || function(url) { call('hikerBridgeOpenMedia', String(url || '')); };
        bridge.open = bridge.open || function(url) { call('hikerBridgeOpen', String(url || '')); };
        bridge.importRule = bridge.importRule || function(rule) { call('hikerBridgeImportRule', stringify(rule)); };
        bridge.evalPrivateJs = bridge.evalPrivateJs || function(code) { return call('hikerBridgeEvalPrivateJs', String(code || '')); };
        bridge.parseLazyRule = bridge.parseLazyRule || function(ruleStr) {
          call('hikerBridgeParseLazyRule', stringify(ruleStr));
          return '';
        };
        bridge.getCookie = function() { return mergeCookies(window.__dcNativeCookie || '', document.cookie || ''); };
        window.hiker = bridge;
        window.fy_bridge_app = bridge;
        window.fba = bridge;
        if (!window.back) window.back = bridge.back;
        if (!window.refreshPage) window.refreshPage = bridge.refreshPage;
      }

      if (!window.__dcRuleLinkImportHook && typeof document !== 'undefined') {
        window.__dcRuleLinkImportHook = true;
        document.addEventListener('click', function(e) {
          try {
            var el = e.target;
            while (el && el.tagName !== 'A') el = el.parentElement;
            if (!el) return;
            var href = (el.getAttribute('href') || '').trim();
            if (/^(?:rule:\/\/|hiker:\/\/import|海阔视界|dcapp1:|dccloud:\/\/)/i.test(href)) {
              e.preventDefault();
              e.stopPropagation();
              if (window.fy_bridge_app && window.fy_bridge_app.importRule) {
                window.fy_bridge_app.importRule(href);
              }
            }
          } catch(_) {}
        }, true);
      }

      if (!window.__dcEmbeddedSniffHook) {
        window.__dcEmbeddedSniffHook = true;
        window.__dcEmbeddedSniffed = window.__dcEmbeddedSniffed || {};
        window.__dcEmbeddedSniffCount = window.__dcEmbeddedSniffCount || 0;
        var streamRe = /(?:\.m3u8|\/m3u8\/|getm3u8|\/hls\/|\.mp4|\.flv|\.mkv|\.webm|\.mpd)(?:$|[?#&])/i;
        var reportStream = function(u) {
          try {
            if (typeof u !== 'string' || u.length < 8) return;
            var abs = u.indexOf('http') === 0 || !window.location ? u : new URL(u, window.location.href).href;
            if (streamRe.test(abs) &&
                !window.__dcEmbeddedSniffed[abs] &&
                window.__dcEmbeddedSniffCount < 256 &&
                window.flutter_inappwebview &&
                typeof window.flutter_inappwebview.callHandler === 'function') {
              window.__dcEmbeddedSniffed[abs] = 1;
              window.__dcEmbeddedSniffCount++;
              window.flutter_inappwebview.callHandler('hikerBridgeSniffMedia', abs);
            }
          } catch(_) {}
        };
        if (typeof window.fetch === 'function') {
          var origFetch = window.fetch;
          window.fetch = function(input) {
            reportStream(typeof input === 'string' ? input : (input && input.url));
            return origFetch.apply(this, arguments);
          };
        }
        if (window.XMLHttpRequest && window.XMLHttpRequest.prototype) {
          var origOpen = window.XMLHttpRequest.prototype.open;
          window.XMLHttpRequest.prototype.open = function(method, url) {
            reportStream(url);
            return origOpen.apply(this, arguments);
          };
        }
      }
    })();
  ''';

  static String wrapUserScript(String script) => '''
    (function() {
      try {
        $script
      } catch(e) {
        console.error('[EmbeddedWebview] extra.js 注入异常: ' + e);
      }
    })();
  ''';
}
