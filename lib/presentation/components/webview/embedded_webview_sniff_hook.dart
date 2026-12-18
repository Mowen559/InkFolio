/// 跨平台（含 Windows 桌面）WebView 流媒体嗅探与媒体静音 JS Hook 工具
///
/// 在禁用原生 `shouldInterceptRequest` 的 Windows WebView2 中，通过注入脚本拦截
/// `fetch`、`XMLHttpRequest.open` 与 `HTMLMediaElement.src`/`currentSrc`，
/// 将发现的媒体流实时上报给 `dcDslMediaDetected` / `HikerBridgeSniff`。
class EmbeddedWebviewSniffHook {
  EmbeddedWebviewSniffHook._();

  static const String mediaSniffAndMuteHookJs = r'''
    (function() {
      if (window.__dcUnifiedMediaHook) return;
      window.__dcUnifiedMediaHook = true;
      var MEDIA_RE = /\.(?:m3u8|mp4|mpd|flv|mkv|webm|mp3|ogg|m4a|aac|flac)(?:$|[?#&])|\/(?:m3u8|hls)\//i;
      var reported = window.__dcReportedMediaSet || {};
      window.__dcReportedMediaSet = reported;

      function inferType(u) {
        var lower = String(u || '').toLowerCase();
        if (/\.(?:mp3|ogg|m4a|aac|flac)(?:$|[?#&])/.test(lower)) return 'audio';
        return 'video';
      }

      function reportMedia(raw) {
        try {
          if (!raw || typeof raw !== 'string') return;
          var u = raw.trim();
          if (u.length < 8 || u.indexOf('blob:') === 0 || !MEDIA_RE.test(u)) return;
          if (reported[u]) return;
          reported[u] = true;
          var payload = JSON.stringify({
            url: u,
            mediaType: inferType(u),
            headers: {
              Referer: location.href || '',
              'User-Agent': navigator.userAgent || ''
            }
          });
          if (window.flutter_inappwebview && typeof window.flutter_inappwebview.callHandler === 'function') {
            window.flutter_inappwebview.callHandler('dcDslMediaDetected', payload);
          }
          if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.dcDslMediaDetected) {
            window.webkit.messageHandlers.dcDslMediaDetected.postMessage(payload);
          }
        } catch (_) {}
      }

      window.__dcReportMedia = reportMedia;

      if (typeof window.fetch === 'function') {
        var origFetch = window.fetch;
        window.fetch = function(input) {
          reportMedia(typeof input === 'string' ? input : (input && input.url));
          return origFetch.apply(this, arguments);
        };
      }

      if (window.XMLHttpRequest && window.XMLHttpRequest.prototype) {
        var origOpen = window.XMLHttpRequest.prototype.open;
        window.XMLHttpRequest.prototype.open = function(method, url) {
          reportMedia(url);
          return origOpen.apply(this, arguments);
        };
      }

      try {
        var proto = window.HTMLMediaElement && window.HTMLMediaElement.prototype;
        if (proto) {
          var desc = Object.getOwnPropertyDescriptor(proto, 'src');
          if (desc && desc.set && desc.configurable) {
            Object.defineProperty(proto, 'src', {
              configurable: true,
              enumerable: desc.enumerable,
              get: desc.get,
              set: function(val) {
                reportMedia(val);
                return desc.set.call(this, val);
              }
            });
          }
          var origPlay = proto.play;
          if (typeof origPlay === 'function') {
            proto.play = function() {
              reportMedia(this.currentSrc || this.src);
              if (window.__dcTabMuted) {
                this.muted = true;
              }
              return origPlay.apply(this, arguments);
            };
          }
        }
      } catch (_) {}

      window.__dcSetTabMuted = function(muted, pauseInactive) {
        window.__dcTabMuted = !!muted;
        try {
          var els = document.querySelectorAll('video, audio');
          for (var i = 0; i < els.length; i++) {
            els[i].muted = !!muted;
            if (muted && pauseInactive && !els[i].paused) {
              els[i].pause();
            }
          }
        } catch (_) {}
      };
    })();
  ''';

  static String buildSetTabMutedJs(bool muted, {bool pauseInactive = true}) =>
      'if(window.__dcSetTabMuted){window.__dcSetTabMuted(${muted ? 'true' : 'false'}, ${pauseInactive ? 'true' : 'false'});}';
}
