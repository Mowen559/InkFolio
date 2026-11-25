import '../../network/http_client.dart';
import '../../router/hiker_action_parser.dart';
import 'headless_webview_fetcher.dart';

/// 无头媒体流地址嗅探器
class HeadlessMediaUrlSniffer {
  HeadlessMediaUrlSniffer._();

  static const String _sniffCheckJs = r'''
    (() => {
      const streams = [];
      function extractNested(raw) {
        if (!raw || typeof raw !== 'string') return null;
        let cur = raw.trim();
        for (let d = 0; d < 3; d++) {
          const m = cur.match(/[?&](?:url|play|playurl|video|media|file|src|target)=((?:https?%3A%2F%2F|https?:\/\/)[^&]+)/i);
          if (!m || !m[1]) break;
          try {
            const dec = decodeURIComponent(m[1]).trim();
            if (/\.(?:m3u8|mp4|flv|ts|mov|mkv|webm)(?:[?#;@]|$)/i.test(dec) || dec.includes('/m3u8/') || dec.includes('getm3u8')) {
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

      for (const raw of streams) {
        if (!raw || typeof raw !== 'string') continue;
        const nested = extractNested(raw);
        if (nested) streams.push(nested);
      }

      const PROBE_REG = /(?:speed_?test|probe|stat_|beacon|ping|test_speed|check_stream|blank\.mp4)/i;
      const STREAM_REG = /(?:\.m3u8|\/m3u8\/|getm3u8|\/hls\/|\.mp4|\.flv|\.mkv|\.webm)(?:$|[?#&])/i;

      return streams.find(url => {
        try {
          if (!url || typeof url !== 'string') return false;
          if (PROBE_REG.test(url)) return false;
          const uri = new URL(url);
          return /^https?:$/.test(uri.protocol) && (
            STREAM_REG.test(uri.pathname) || STREAM_REG.test(uri.search) || STREAM_REG.test(url)
          );
        } catch (_) { return false; }
      }) || null;
    })()
  ''';

  static Future<({String url, Map<String, String> headers})?> sniffMediaUrl({
    required String targetUrl,
    required Map<String, String> headers,
    required Future<void> cancelled,
  }) async {
    final result = await HeadlessWebViewFetcher.fetchCodeByWebView(
      targetUrl,
      {
        'headers': headers,
        'timeout': 12000,
        'allowMediaAutoplay': true,
        'observeMediaRequests': true,
        'blockStaticAssets': true,
        'checkJs': _sniffCheckJs,
      },
      cancelled: cancelled,
    );
    final stream = Uri.tryParse(result.html);
    if (stream == null ||
        stream.host.isEmpty ||
        !const {'http', 'https'}.contains(stream.scheme)) {
      return null;
    }
    final page = Uri.tryParse(result.url);
    final requestHeaders = <String, String>{...headers};
    if (page != null && page.origin != stream.origin) {
      requestHeaders.removeWhere(
        (key, _) =>
            const {'cookie', 'authorization', 'host'}.contains(key.toLowerCase()),
      );
    }
    if (!requestHeaders.keys.any((key) => key.toLowerCase() == 'user-agent')) {
      requestHeaders['User-Agent'] = AppHttpClient.defaultUa;
    }
    if (!requestHeaders.keys.any((key) => key.toLowerCase() == 'referer') &&
        page != null) {
      requestHeaders['Referer'] =
          page.origin == stream.origin ? result.url : '${page.origin}/';
    }
    if (page?.origin == stream.origin &&
        result.cookie.isNotEmpty &&
        !requestHeaders.keys.any((key) => key.toLowerCase() == 'cookie')) {
      requestHeaders['Cookie'] = result.cookie;
    }
    return (url: stream.toString(), headers: requestHeaders);
  }

  static bool isMediaStream(String url) =>
      HikerActionParser.parseMediaNavigation(url) != null;
}
