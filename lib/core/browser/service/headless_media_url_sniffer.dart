import 'dart:convert';
import '../../network/hybrid_cookie_bridge.dart';
import '../../router/hiker_action_parser.dart';
import '../headless_media_sniffer.dart';
import 'extensionless_media_prober.dart';
import 'headless_webview_fetcher.dart';
import 'x5_rule_uri_parser.dart';

/// 无头媒体流地址嗅探器
class HeadlessMediaUrlSniffer {
  HeadlessMediaUrlSniffer._();

  static const String _sniffCheckJs = r'''
    (() => {
      if (window.__dcParsedMediaUrl && typeof window.__dcParsedMediaUrl === 'string') {
        const direct = window.__dcParsedMediaUrl.trim();
        if (/^https?:\/\//i.test(direct)) return [direct];
      }
      const streams = [];
      function extractNested(raw) {
        if (!raw || typeof raw !== 'string') return null;
        let cur = raw.trim();
        for (let d = 0; d < 3; d++) {
          const m = cur.match(/[?&](?:url|play|playurl|video|media|file|src|target)=((?:https?%3A%2F%2F|https?:\/\/)[^&]+)/i);
          if (!m || !m[1]) break;
          try {
            const dec = decodeURIComponent(m[1]).trim();
            if (/\.(?:m3u8|mp4|flv|ts|mov|mkv|webm|mpd)(?:[?#;@]|$)/i.test(dec) || dec.includes('/m3u8/') || dec.includes('getm3u8') || dec.includes('/hls/')) {
              cur = dec;
              continue;
            }
          } catch (_) {}
          break;
        }
        return cur !== raw ? cur : null;
      }

      function collect(w) {
        try {
          if (!w) return;
          if (w.document) {
            for (const video of w.document.querySelectorAll('video, video source')) {
              streams.push(video.currentSrc || video.src || '');
              try { video.muted = true; video.play?.(); } catch(_) {}
            }
            const btn = w.document.querySelector('.dplayer-play-icon, .vjs-big-play-button, .play-button, .btn-play-trigger, .fed-play-btns, [class*="play-btn"], #play-btn');
            if (btn) try { btn.click(); } catch(_) {}
          }
          if (w.player_aaaa && w.player_aaaa.url) streams.push(w.player_aaaa.url);
          if (w.player_data && w.player_data.url) streams.push(w.player_data.url);
          if (w.MacPlayer && w.MacPlayer.PlayUrl) streams.push(w.MacPlayer.PlayUrl);
          if (w.performance && typeof w.performance.getEntriesByType === 'function') {
            streams.push(...w.performance.getEntriesByType('resource').map(r => r.name));
          }
          if (w.frames && w.frames.length) {
            for (let i = 0; i < w.frames.length; i++) {
              collect(w.frames[i]);
            }
          }
        } catch (_) {}
      }
      collect(window);
      streams.push(...(window._capturedUrls || []));
      streams.push(...(window._xhrCapturedUrls || []));

      for (const raw of streams.slice()) {
        if (!raw || typeof raw !== 'string') continue;
        const nested = extractNested(raw);
        if (nested) streams.push(nested);
      }

      const PROBE_REG = /(?:speed_?test|probe|stat_|beacon|ping|test_speed|check_stream|blank\.mp4|doubleclick\.net|googlesyndication\.com|googleadservices\.com|pos\.baidu\.com|cpro\.baidu\.com|tanx\.com|miaozhen\.com|admaster\.com\.cn|\/(?:ad|ads|advert|preroll|pre[-_]?roll|midroll|postroll|guanggao|sponsor|ad[-_]?video|advideo|adplay)(?:\/|[?#._-]|$)|[?&](?:ad_type|adid|ad_id|ad_|preroll)=|promo_video)/i;
      const STREAM_REG = /(?:\.m3u8|\/m3u8\/|getm3u8|\/hls\/|\.mp4|\.flv|\.mkv|\.webm|\.mpd)(?:$|[?#&])/i;

      const valid = [];
      const seen = new Set();
      for (const url of streams) {
        try {
          if (!url || typeof url !== 'string') continue;
          const clean = url.trim();
          if (!clean || seen.has(clean) || PROBE_REG.test(clean)) continue;
          const uri = new URL(clean);
          if (/^https?:$/.test(uri.protocol) && (STREAM_REG.test(uri.pathname) || STREAM_REG.test(uri.search) || STREAM_REG.test(clean))) {
            seen.add(clean);
            valid.push(clean);
          }
        } catch (_) {}
      }
      return valid.length ? valid : null;
    })()
  ''';

  static Future<({String url, Map<String, String> headers})?> sniffMediaUrl({
    required String targetUrl,
    required Map<String, String> headers,
    required Future<void> cancelled,
    String? innerJs,
  }) async {
    final observedUrls = <String>{};
    final bridgeJs = (innerJs != null && innerJs.trim().isNotEmpty)
        ? X5RuleUriParser.buildFinishParseBridgeJs(innerJs)
        : '';
    final result = await HeadlessWebViewFetcher.fetchCodeByWebView(
      targetUrl,
      {
        'headers': headers,
        'timeout': 9000,
        'allowMediaAutoplay': true,
        'observeMediaRequests': true,
        'earlyMediaSniff': true,
        'blockStaticAssets': true,
        'isWebRule': true,
        if (bridgeJs.isNotEmpty) 'js': bridgeJs,
        'checkJs': _sniffCheckJs,
      },
      cancelled: cancelled,
      onResourceUrl: (u) {
        if (observedUrls.length < 256) observedUrls.add(u);
      },
    );

    final candidates = <String>[];
    try {
      final decoded = jsonDecode(result.html);
      if (decoded is List) {
        candidates.addAll(decoded.map((e) => e.toString()));
      } else if (result.html.startsWith('http')) {
        candidates.add(result.html);
      }
    } catch (_) {
      if (result.html.startsWith('http')) candidates.add(result.html);
    }

    var bestUrl = HeadlessMediaSniffer.pickBestMediaStream(candidates);
    // 正则快路径未命中时，对 WebView 捕获的无后缀 URL 执行轻量 Content-Type / 魔数异步探测
    if (bestUrl == null && observedUrls.isNotEmpty) {
      bestUrl = await ExtensionlessMediaProber.probeCandidates(
        candidates: observedUrls,
        headers: headers,
        pageUrl: targetUrl,
        cancelled: cancelled,
      );
    }
    final stream = bestUrl != null ? Uri.tryParse(bestUrl) : null;
    if (stream == null ||
        stream.host.isEmpty ||
        !const {'http', 'https'}.contains(stream.scheme)) {
      return null;
    }
    final streamCookie = stream.host.isNotEmpty
        ? HybridCookieBridge.instance.getMergedCookieForHost(stream.host)
        : '';
    final requestHeaders = HeadlessMediaSniffer.buildPlaybackHeaders(
      streamUri: stream,
      pageUri: Uri.tryParse(result.url),
      baseHeaders: headers,
      pageUrl: result.url,
      cookie: result.cookie,
      streamCookie: streamCookie,
    );
    return (url: stream.toString(), headers: requestHeaders);
  }

  /// 桌面端运行移动端 UA 时的全息移动环境仿真脚本（对齐 Electron hiker-browser-preload.js）
  static const String mobileEnvironmentPatchJs = r'''
    (() => {
      try {
        const ua = String(navigator.userAgent || '');
        if (!/Android|iPhone|iPad|iPod|Mobile/i.test(ua)) return;
        const targetPlatform = /iPhone|iPad|iPod/i.test(ua) ? 'iPhone' : 'Linux armv8l';
        const define = (obj, prop, getter) => {
          try { Object.defineProperty(obj, prop, { get: getter, configurable: true, enumerable: true }); } catch (_) {}
        };
        define(navigator, 'platform', () => targetPlatform);
        define(navigator, 'maxTouchPoints', () => 5);
        define(navigator, 'webdriver', () => false);
        if (navigator.userAgentData) {
          const isAndroid = /Android/i.test(ua);
          define(navigator.userAgentData, 'platform', () => (isAndroid ? 'Android' : 'iOS'));
          define(navigator.userAgentData, 'mobile', () => true);
        }
        if (typeof window !== 'undefined') {
          if (!('ontouchstart' in window)) window.ontouchstart = null;
          if (window.screen && !window.screen.orientation) {
            define(window.screen, 'orientation', () => ({ angle: 0, type: 'portrait-primary', onchange: null }));
          }
        }
      } catch (_) {}
    })();
  ''';

  static bool isMediaStream(String url) =>
      !HeadlessMediaSniffer.isProbeOrAdUrl(url) &&
      HikerActionParser.parseMediaNavigation(url) != null;

  static const String headlessAudioMuteJs = r'''
    (() => {
      try {
        const muteMedia = (el) => { try { el.muted = true; el.volume = 0; } catch (_) {} };
        const proto = typeof HTMLMediaElement !== 'undefined' ? HTMLMediaElement.prototype : null;
        if (proto && typeof proto.play === 'function') {
          const origPlay = proto.play;
          proto.play = function(...args) { muteMedia(this); return origPlay.apply(this, args); };
        }
        if (typeof document !== 'undefined') {
          document.addEventListener('play', (e) => muteMedia(e.target), true);
        }
      } catch (_) {}
    })();
  ''';
}
