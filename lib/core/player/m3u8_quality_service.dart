import 'package:dio/dio.dart';
import '../network/http_client.dart';
import '../router/hiker_action_parser.dart';
import 'player_stall_watchdog.dart';
export 'player_quality_memory.dart';
export 'player_track_quality_enricher.dart';

/// M3U8 码率与画质分级轨道模型（支持 DASH 音视频分离外挂音轨 audioUrl）
class M3u8Track {
  final String label;
  final String url;
  final int bandwidth;
  final String? resolution;
  final bool isDefault;
  final Map<String, String> headers;
  final String? audioUrl;

  const M3u8Track({
    required this.label,
    required this.url,
    required this.bandwidth,
    this.resolution,
    this.isDefault = false,
    this.headers = const {},
    this.audioUrl,
  });
}

/// M3U8 Master 码率感知与画质置顶中枢 (遵循规范 6.3 蓝光原画置顶与非空保留原则)
class M3u8QualityService {
  static final M3u8QualityService instance = M3u8QualityService._init();

  M3u8QualityService._init();

  /// 静态兼容探测接口
  static Future<List<M3u8Track>> detectAndParseQualities(String masterUrl) =>
      instance.fetchAndAnalyze(masterUrl);

  // 停运、虚假广告与恶意引流切片拦截正则
  static final RegExp _blockedMediaRegex = RegExp(
    r'(?:trgfd\.cn/66\.m3u8|v\.trgfd\.cn/66|(?:/|^)66\.m3u8(?:[?#;@&]|$)|/404\.mp4(?:[?#;@&]|$)|baidu\.com/404|/stop\.mp4(?:[?#;@&]|$)|/error\.mp4(?:[?#;@&]|$)|/block\.mp4(?:[?#;@&]|$)|/403\.mp4(?:[?#;@&]|$)|huohua\.app)',
    caseSensitive: false,
  );

  /// 检查是否为停运或恶意假源
  bool isBlockedOrDecommissioned(String url) {
    if (url.trim().isEmpty) return false;
    return _blockedMediaRegex.hasMatch(url.trim());
  }

  /// 检查链接是否可能为 M3U8 索引 (兼容海阔 ; {Referer@...} 后缀)
  bool isM3u8(String url) {
    final clean = HikerActionParser.extractUrlAndHeaders(url).url;
    final lower = clean.toLowerCase();
    final path = lower.split('?')[0];
    return path.endsWith('.m3u8') ||
        lower.contains('.m3u8#') ||
        lower.contains('.m3u8?') ||
        lower.contains('/hls/') ||
        lower.contains('/m3u8/');
  }

  /// 异步探测并解析 Master 聚合播放列表，按最高物理码率置顶排序
  Future<List<M3u8Track>> fetchAndAnalyze(
    String masterUrl, {
    Map<String, String>? headers,
  }) async {
    final extracted = HikerActionParser.extractUrlAndHeaders(
      masterUrl,
      initialHeaders: headers,
    );
    final cleanUrl = extracted.url;
    if (cleanUrl.isEmpty || isBlockedOrDecommissioned(cleanUrl)) return [];

    // 本地去广告缓存文件直接作为原画直出，不发起 HTTP 探测
    if (!cleanUrl.startsWith('http://') && !cleanUrl.startsWith('https://')) {
      return [
        M3u8Track(
          label: '原画直链',
          url: cleanUrl,
          bandwidth: 0,
          isDefault: true,
        ),
      ];
    }

    try {
      final content = await AppHttpClient.instance.fetchText(
        cleanUrl,
        headers: extracted.headers.isNotEmpty ? extracted.headers : null,
        timeoutMs: 6000,
        silent: true,
        direct: true,
      );

      if (content.isEmpty) {
        // 请求失败（如 HTTP 404 或网络不可达），返回空，触发备用线路平滑切换
        return [];
      }

      if (!content.contains('#EXTM3U')) {
        // 非 M3U 格式，返回单一默认轨道
        return [
          M3u8Track(
            label: inferQualityFromHint(url: cleanUrl) ?? '自动画质',
            url: cleanUrl,
            bandwidth: 0,
            isDefault: true,
          ),
        ];
      }

      final tracks = parseMasterPlaylist(content, cleanUrl, headers: extracted.headers);
      if (tracks.isEmpty) {
        if (!content.contains('#EXT-X-STREAM-INF') && !content.contains('#EXT-X-ENDLIST')) {
          PlayerStallWatchdog.markConfirmedLiveUrl(cleanUrl);
        }
        // 单一切片流：先依据 URL/标签推断，缺失时通过首片 HEAD 估算物理码率映射 4K/1080P/720P/360P
        var estimatedBw = 0;
        if (inferQualityFromHint(url: cleanUrl) == null) {
          estimatedBw = await _estimateSingleVariantBitrate(content, cleanUrl, extracted.headers);
        }
        return [
          M3u8Track(
            label: inferQualityFromHint(url: cleanUrl, bandwidth: estimatedBw) ?? '自动画质',
            url: cleanUrl,
            bandwidth: estimatedBw,
            isDefault: true,
            headers: extracted.headers,
          ),
        ];
      }

      return tracks;
    } catch (_) {
      // 容错返回空列表触发备用源
      return [];
    }
  }

  Future<int> _estimateSingleVariantBitrate(
    String content,
    String playlistUrl,
    Map<String, String> headers,
  ) async {
    double? segSeconds;
    String? firstSegPath;
    for (final rawLine in content.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXTINF:')) {
        final durText = line.substring('#EXTINF:'.length).split(',').first.trim();
        segSeconds = double.tryParse(durText);
      } else if (!line.startsWith('#') && segSeconds != null && segSeconds > 0.2) {
        firstSegPath = line;
        break;
      }
    }
    if (firstSegPath == null || segSeconds == null || segSeconds <= 0.2) return 0;
    try {
      final segUrl = _resolveUrl(playlistUrl, firstSegPath);
      if (segUrl == null) return 0;
      final resp = await AppHttpClient.instance.directDio.head<void>(
        segUrl,
        options: Options(
          headers: headers.isNotEmpty ? headers : null,
          sendTimeout: const Duration(milliseconds: 1200),
          receiveTimeout: const Duration(milliseconds: 1200),
        ),
      );
      final len = int.tryParse(resp.headers.value('content-length') ?? '') ?? 0;
      if (len <= 0) return 0;
      return ((len * 8) / segSeconds).round();
    } catch (_) {
      return 0;
    }
  }

  /// 基于解码像素宽高映射标准画质标签（对齐 Electron maxDim/minDim，兼容竖屏短剧、超宽银幕与 8K）
  static String? formatResolutionLabel(int? width, int? height) {
    final w = width ?? 0;
    final h = height ?? 0;
    if (w <= 0 && h <= 0) return null;
    final maxDim = w > h ? w : h;
    final minDim = w > h ? h : w;
    if (maxDim >= 7000 || minDim >= 4000) return '8K';
    if (maxDim >= 3600 || minDim >= 2000) return '4K';
    if (maxDim >= 2400 || minDim >= 1350) return '2K';
    if (maxDim >= 1700 || minDim >= 950) return '1080P';
    if (maxDim >= 1150 || minDim >= 650) return '720P';
    if (maxDim >= 750 || minDim >= 420) return '480P';
    if (maxDim >= 500 || minDim >= 300) return '360P';
    return '360P';
  }

  static final RegExp _q8kRegex = RegExp(r'(?:^|[^a-z0-9])(?:8k|4320p?)(?:60|50|30|24)?(?:fps)?(?:[^a-z0-9]|$)', caseSensitive: false);
  static final RegExp _q4kRegex = RegExp(r'(?:^|[^a-z0-9])(?:4k|2160p?|uhd)(?:60|50|30|24)?(?:fps)?(?:[^a-z0-9]|$)', caseSensitive: false);
  static final RegExp _q2kRegex = RegExp(r'(?:^|[^a-z0-9])(?:2k|1440p?|qhd)(?:60|50|30|24)?(?:fps)?(?:[^a-z0-9]|$)', caseSensitive: false);
  static final RegExp _q1080Regex = RegExp(r'(?:^|[^a-z0-9])(?:1080p?|fhd)(?:60|50|30|24)?(?:fps)?(?:[^a-z0-9]|$)', caseSensitive: false);
  static final RegExp _q720Regex = RegExp(r'(?:^|[^a-z0-9])720p?(?:60|50|30|24)?(?:fps)?(?:[^a-z0-9]|$)', caseSensitive: false);
  static final RegExp _q480Regex = RegExp(r'(?:^|[^a-z0-9])(?:540p?|480p?)(?:[^a-z0-9]|$)', caseSensitive: false);
  static final RegExp _q360Regex = RegExp(r'(?:^|[^a-z0-9])360p?(?:[^a-z0-9]|$)', caseSensitive: false);
  static final RegExp _q1080ZhRegex = RegExp(r'蓝光|超清', caseSensitive: false);
  static final RegExp _q720ZhRegex = RegExp(r'高清|(?:^|[^a-z0-9])hd(?:[^a-z0-9]|$)', caseSensitive: false);
  static final RegExp _q480ZhRegex = RegExp(r'普清|标清|(?:^|[^a-z0-9])sd(?:[^a-z0-9]|$)', caseSensitive: false);
  static final RegExp _q360ZhRegex = RegExp(r'流畅|(?:^|[^a-z0-9])ld(?:[^a-z0-9]|$)', caseSensitive: false);
  static final RegExp _standaloneOriginalRegex = RegExp(r'^\s*原画\s*$');

  static final RegExp _genericRouteLabelRegex = RegExp(
    r'^(?:默认线路|默认|自动|自动画质|原画直链|备用线路|备用|(?:线路|专线|路线|通道|源)\s*\d*)$',
    caseSensitive: false,
  );

  static bool isGenericRouteLabel(String? label) {
    final clean = sanitizeRouteLabel(label ?? '');
    return clean.isEmpty || _genericRouteLabelRegex.hasMatch(clean);
  }

  /// 清理海阔规则线路标题中的装饰 emoji、图标前缀与冗余括号说明
  static String sanitizeRouteLabel(String raw) {
    var clean = raw
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll(RegExp(r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}⚡▶▸►●•]+', unicode: true), '')
        .trim();
    clean = clean.replaceAll(RegExp(r'\s*[（(][^()（）]*(?:延迟|推荐|秒播|线路|默认)[^()（）]*[）)]\s*$'), '').trim();
    return clean;
  }

  /// 从轨道分辨率、标题、URL 或码率推断标准画质（4K / 1080P / 720P / 360P）
  static String? inferQualityFromHint({
    String? label,
    String? url,
    int bandwidth = 0,
    String? resolution,
  }) {
    if (resolution != null && resolution.contains('x')) {
      final parts = resolution.toLowerCase().split('x');
      if (parts.length == 2) {
        final w = int.tryParse(parts[0].trim());
        final h = int.tryParse(parts[1].trim());
        final resLabel = formatResolutionLabel(w, h);
        if (resLabel != null) return resLabel;
      }
    }
    final combined = '${label ?? ''} ${url ?? ''}'.toLowerCase();
    if (_q8kRegex.hasMatch(combined)) return '8K';
    if (_q4kRegex.hasMatch(combined)) return '4K';
    if (_q2kRegex.hasMatch(combined)) return '2K';
    if (_q1080Regex.hasMatch(combined)) return '1080P';
    if (_q720Regex.hasMatch(combined)) return '720P';
    if (_q480Regex.hasMatch(combined)) return '480P';
    if (_q360Regex.hasMatch(combined)) return '360P';
    if (_standaloneOriginalRegex.hasMatch(sanitizeRouteLabel(label ?? ''))) return '原画';
    if (_q1080ZhRegex.hasMatch(combined)) return '1080P';
    if (_q720ZhRegex.hasMatch(combined)) return '720P';
    if (_q480ZhRegex.hasMatch(combined)) return '480P';
    if (_q360ZhRegex.hasMatch(combined)) return '360P';
    if (bandwidth >= 25000000) return '8K';
    if (bandwidth >= 10000000) return '4K';
    if (bandwidth >= 6500000) return '2K';
    if (bandwidth >= 2800000) return '1080P';
    if (bandwidth >= 1200000) return '720P';
    if (bandwidth >= 650000) return '480P';
    if (bandwidth > 0) return '360P';
    return null;
  }

  /// 计算顶栏与轨道记录展示文本：尽量只保留标准视频画质，并保留网盘独立「原画」语义
  static String resolveDisplayBadgeLabel({
    String? trackLabel,
    String? trackUrl,
    String? trackResolution,
    int trackBandwidth = 0,
    int? videoWidth,
    int? videoHeight,
  }) {
    final cleanLabel = sanitizeRouteLabel(trackLabel ?? '');
    if (_standaloneOriginalRegex.hasMatch(cleanLabel)) return '原画';
    final decoded = formatResolutionLabel(videoWidth, videoHeight);
    final hinted = inferQualityFromHint(
      label: trackLabel,
      url: trackUrl,
      bandwidth: trackBandwidth,
      resolution: trackResolution,
    );
    final quality = decoded ?? hinted;
    if (quality != null) return quality;
    if (cleanLabel.isEmpty || _genericRouteLabelRegex.hasMatch(cleanLabel)) {
      return '自动画质';
    }
    return cleanLabel;
  }

  /// 解析 Master M3U8 文本，提取所有画质与带宽
  List<M3u8Track> parseMasterPlaylist(
    String content,
    String baseUrl, {
    Map<String, String> headers = const {},
  }) {
    final lines = content.split('\n');
    final tracks = <M3u8Track>[];

    final bandwidthReg = RegExp(r'(?:^|[:,\s])BANDWIDTH=(\d+)', caseSensitive: false);
    final avgBandwidthReg = RegExp(r'AVERAGE-BANDWIDTH=(\d+)', caseSensitive: false);
    final resolutionReg = RegExp(r'RESOLUTION=(\d+x\d+)', caseSensitive: false);
    final nameReg = RegExp(r'NAME="([^"]+)"', caseSensitive: false);

    int? currentBandwidth;
    String? currentResolution;
    String? currentName;

    for (int i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;

      if (line.startsWith('#EXT-X-STREAM-INF:')) {
        final bwMatch = bandwidthReg.firstMatch(line) ?? avgBandwidthReg.firstMatch(line);
        currentBandwidth = bwMatch != null ? int.tryParse(bwMatch.group(1) ?? '0') : 0;
        final resMatch = resolutionReg.firstMatch(line);
        currentResolution = resMatch?.group(1);
        currentName = nameReg.firstMatch(line)?.group(1)?.trim();
      } else if (!line.startsWith('#') && currentBandwidth != null) {
        // 发现实际子切片 URL
        final resolvedUrl = _resolveUrl(baseUrl, line);
        final bw = currentBandwidth;
        currentBandwidth = null;
        final resHint = currentResolution;
        currentResolution = null;
        final nameHint = currentName;
        currentName = null;
        if (resolvedUrl == null) continue;
        final label = inferQualityFromHint(
              label: nameHint,
              url: resolvedUrl,
              bandwidth: bw,
              resolution: resHint,
            ) ??
            '自动画质';

        tracks.add(M3u8Track(
          label: label,
          url: resolvedUrl,
          bandwidth: bw,
          resolution: resHint,
          headers: headers,
        ));
      }
    }

    if (tracks.isEmpty) return [];

    // 核心规范：物理码率降序排序，最高画质置顶为第一顺位
    tracks.sort((a, b) => b.bandwidth.compareTo(a.bandwidth));

    // 标记最高画质为默认
    final result = <M3u8Track>[];
    for (int i = 0; i < tracks.length; i++) {
      final t = tracks[i];
      result.add(M3u8Track(
        label: t.label,
        url: t.url,
        bandwidth: t.bandwidth,
        resolution: t.resolution,
        isDefault: i == 0,
        headers: t.headers,
      ));
    }

    return result;
  }

  String? _resolveUrl(String base, String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      final u = Uri.tryParse(trimmed);
      return (u != null && u.hasScheme && u.host.isNotEmpty) ? trimmed : null;
    }
    final uri = Uri.tryParse(base);
    if (uri != null) {
      try {
        final resolved = uri.resolve(trimmed);
        return resolved.host.isNotEmpty ? resolved.toString() : null;
      } catch (_) {}
    }
    return null;
  }
}
