import '../network/http_client.dart';
import '../router/hiker_action_parser.dart';

/// M3U8 码率与画质分级轨道模型
class M3u8Track {
  final String label;
  final String url;
  final int bandwidth;
  final String? resolution;
  final bool isDefault;
  final Map<String, String> headers;

  const M3u8Track({
    required this.label,
    required this.url,
    required this.bandwidth,
    this.resolution,
    this.isDefault = false,
    this.headers = const {},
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
    final lower = clean.toLowerCase().split('?')[0];
    return lower.endsWith('.m3u8') || clean.contains('.m3u8#') || clean.contains('/hls/');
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
      );

      if (content.isEmpty) {
        // 请求失败（如 HTTP 404 或网络不可达），返回空，触发备用线路平滑切换
        return [];
      }

      if (!content.contains('#EXTM3U')) {
        // 非 M3U 格式，返回单一默认轨道
        return [
          M3u8Track(
            label: '原画直链',
            url: cleanUrl,
            bandwidth: 0,
            isDefault: true,
          ),
        ];
      }

      final tracks = parseMasterPlaylist(content, cleanUrl);
      if (tracks.isEmpty) {
        // 单一切片流，无子轨道
        return [
          M3u8Track(
            label: '默认线路',
            url: cleanUrl,
            bandwidth: 0,
            isDefault: true,
          ),
        ];
      }

      return tracks;
    } catch (_) {
      // 容错返回空列表触发备用源
      return [];
    }
  }

  /// 解析 Master M3U8 文本，提取所有画质与带宽
  List<M3u8Track> parseMasterPlaylist(String content, String baseUrl) {
    final lines = content.split('\n');
    final tracks = <M3u8Track>[];

    final bandwidthReg = RegExp(r'BANDWIDTH=(\d+)', caseSensitive: false);
    final resolutionReg = RegExp(r'RESOLUTION=(\d+x\d+)', caseSensitive: false);

    int? currentBandwidth;
    String? currentResolution;

    for (int i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;

      if (line.startsWith('#EXT-X-STREAM-INF:')) {
        final bwMatch = bandwidthReg.firstMatch(line);
        if (bwMatch != null) {
          currentBandwidth = int.tryParse(bwMatch.group(1) ?? '0');
        }

        final resMatch = resolutionReg.firstMatch(line);
        if (resMatch != null) {
          currentResolution = resMatch.group(1);
        }
      } else if (!line.startsWith('#') && currentBandwidth != null) {
        // 发现实际子切片 URL
        final resolvedUrl = _resolveUrl(baseUrl, line);

        String label;
        final bw = currentBandwidth;
        if (bw >= 3800000 || (currentResolution != null && currentResolution.contains('1080'))) {
          label = '蓝光 1080P';
        } else if (bw >= 2000000 || (currentResolution != null && currentResolution.contains('720'))) {
          label = '超清 720P';
        } else if (bw >= 1000000) {
          label = '高清 540P';
        } else {
          label = '标清';
        }

        if (currentResolution != null) {
          label += ' (${currentResolution.split('x').last}P)';
        }

        tracks.add(M3u8Track(
          label: label,
          url: resolvedUrl,
          bandwidth: currentBandwidth,
          resolution: currentResolution,
        ));

        currentBandwidth = null;
        currentResolution = null;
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
      ));
    }

    return result;
  }

  String _resolveUrl(String base, String path) {
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return path;
    }
    final uri = Uri.tryParse(base);
    if (uri != null) {
      return uri.resolve(path).toString();
    }
    return path;
  }
}
