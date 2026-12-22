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
        bridge.refreshPage = function() { try { location.reload(); } catch(_) {} };
        bridge.refreshX5WebView = bridge.refreshX5WebView || function(url) { call('hikerBridgeRefreshWebView', String(url || '')); };
        bridge.putVar = function(k, v) {
          var keyStr = String(k || '');
          if (!window.__hiker_vars) window.__hiker_vars = {};
          window.__hiker_vars[keyStr] = v;
          call('hikerBridgePutVar', keyStr, stringify(v));
        };
        bridge.putMyVar = bridge.putVar;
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
        bridge.parseLazyRule = bridge.parseLazyRule || function(ruleStr, cbOrInput) {
          var p = call('hikerBridgeParseLazyRule', stringify(ruleStr), typeof cbOrInput === 'function' ? '' : stringify(cbOrInput));
          if (typeof cbOrInput === 'function' && p && typeof p.then === 'function') {
            p.then(function(res) { try { cbOrInput(res || ''); } catch(_) {} });
          }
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

  /// TV 遥控器 D-Pad 焦点联动脚本：
  /// 识别轮播/卡片列表内可交互项，提供聚焦描边、左右切换及确定激活能力。
  static const String tvDpadNavigationScript = r'''
    (function() {
      if (window.__dcTvNavReady) return;
      window.__dcTvNavReady = true;
      var cursor = -1;
      var cls = '__dc-tv-focused';
      var ensureStyle = function() {
        if (document.getElementById('__dc_tv_focus_style')) return;
        var st = document.createElement('style');
        st.id = '__dc_tv_focus_style';
        st.innerHTML = '.' + cls + ' { outline: 2.5px solid #38bdf8 !important; outline-offset: 2px !important; box-shadow: 0 0 0 2px rgba(255,255,255,0.85), 0 0 12px rgba(56,189,248,0.55) !important; border-radius: 8px; }';
        (document.head || document.documentElement).appendChild(st);
      };
      var collectItems = function() {
        var nodes = document.querySelectorAll('.swiper-slide, [data-slide], .carousel-item, .slide-item, .banner-item, a[href], [onclick], [role="button"], .card, .item, li');
        var list = [];
        for (var i = 0; i < nodes.length; i++) {
          var el = nodes[i];
          var rect = el.getBoundingClientRect ? el.getBoundingClientRect() : null;
          if (!rect || rect.width < 16 || rect.height < 16) continue;
          var dup = false;
          for (var j = 0; j < list.length; j++) {
            if (list[j].contains(el)) {
              list[j] = el;
              dup = true;
              break;
            }
            if (el.contains(list[j])) {
              dup = true;
              break;
            }
          }
          if (!dup) list.push(el);
        }
        return list;
      };
      var clearMark = function() {
        var prev = document.querySelectorAll('.' + cls);
        for (var i = 0; i < prev.length; i++) prev[i].classList.remove(cls);
      };
      var applyFocus = function(items) {
        clearMark();
        if (!items.length || cursor < 0 || cursor >= items.length) return false;
        ensureStyle();
        var el = items[cursor];
        el.classList.add(cls);
        try {
          el.scrollIntoView({ behavior: 'smooth', inline: 'center', block: 'nearest' });
        } catch(_) {}
        return true;
      };
      var initialIndex = function(items) {
        for (var i = 0; i < items.length; i++) {
          if (items[i].classList.contains('swiper-slide-active') || items[i].classList.contains('active')) return i;
        }
        return 0;
      };
      window.__dcTvFocus = function(active) {
        if (!active) { clearMark(); return false; }
        var items = collectItems();
        if (!items.length) return false;
        cursor = (cursor >= 0 && cursor < items.length) ? cursor : initialIndex(items);
        return applyFocus(items);
      };
      window.__dcTvStep = function(delta) {
        var items = collectItems();
        if (!items.length) {
          try { window.scrollBy((delta || 1) * 180, 0); } catch(_) {}
          return false;
        }
        if (cursor < 0 || cursor >= items.length) {
          cursor = initialIndex(items);
        } else {
          cursor = Math.max(0, Math.min(items.length - 1, cursor + (delta || 0)));
        }
        return applyFocus(items);
      };
      window.__dcTvActivate = function() {
        var items = collectItems();
        if (!items.length) return false;
        var idx = (cursor >= 0 && cursor < items.length) ? cursor : initialIndex(items);
        var el = items[idx];
        var clickable = (el.matches && el.matches('a[href],[onclick],[role="button"],button'))
            ? el
            : (el.querySelector && el.querySelector('a[href],[onclick],[role="button"],button')) || el;
        clickable.click();
        return true;
      };
    })();
  ''';
}
