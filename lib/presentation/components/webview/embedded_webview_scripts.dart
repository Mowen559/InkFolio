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
        var bridge = {
          __initialized: true,
          __v2: true,
          writeFile: function(path, content) {
            return call('hikerBridgeWriteFile', String(path || ''), stringify(content));
          },
          readFile: function(path) {
            return call('hikerBridgeReadFile', String(path || '')) || '';
          },
          fileExist: function(path) {
            return call('hikerBridgeFileExist', String(path || '')) || false;
          },
          deleteFile: function(path) {
            return call('hikerBridgeDeleteFile', String(path || '')) || false;
          },
          toast: function(msg) { call('hikerBridgeToast', String(msg || '')); },
          copy: function(text) { call('hikerBridgeCopy', String(text || '')); },
          back: function(refresh) { call('hikerBridgeBack', refresh !== false); },
          refreshPage: function() { call('hikerBridgeBack', true); },
          refreshX5WebView: function(url) { call('hikerBridgeRefreshWebView', String(url || '')); },
          putVar: function(k, v) { call('hikerBridgePutVar', String(k || ''), stringify(v)); },
          putMyVar: function(k, v) { call('hikerBridgePutVar', String(k || ''), stringify(v)); },
          getVar: function(k, def) {
            return call('hikerBridgeGetVar', String(k || ''), String(def === undefined ? '' : def)) || (def || '');
          },
          getMyVar: function(k, def) {
            return call('hikerBridgeGetVar', String(k || ''), String(def === undefined ? '' : def)) || (def || '');
          },
          clearVar: function(k) { call('hikerBridgeClearVar', String(k || '')); },
          clearMyVar: function(k) { call('hikerBridgeClearVar', String(k || '')); },
          openMedia: function(url) { call('hikerBridgeOpenMedia', String(url || '')); },
          open: function(url) { call('hikerBridgeOpen', String(url || '')); },
          evalPrivateJs: function(code) { return call('hikerBridgeEvalPrivateJs', String(code || '')); },
          getCookie: function() { return document.cookie || ''; }
        };
        window.hiker = bridge;
        window.fy_bridge_app = bridge;
        window.fba = bridge;
        if (!window.back) window.back = bridge.back;
        if (!window.refreshPage) window.refreshPage = bridge.refreshPage;
      }

      if (!window.__dcEmbeddedSniffHook) {
        window.__dcEmbeddedSniffHook = true;
        var streamRe = /(?:\.m3u8|\/m3u8\/|getm3u8|\/hls\/|\.mp4|\.flv|\.mkv|\.webm|\.mpd)(?:$|[?#&])/i;
        var reportStream = function(u) {
          try {
            if (typeof u !== 'string' || u.length < 8) return;
            var abs = u.indexOf('http') === 0 || !window.location ? u : new URL(u, window.location.href).href;
            if (streamRe.test(abs) && window.flutter_inappwebview) {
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
