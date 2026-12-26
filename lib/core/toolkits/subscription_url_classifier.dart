import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import '../engine/hiker_github_mirror_router.dart';
import 'toolkit_models.dart';
import 'tvbox_config_decryptor.dart';
import 'tvbox_live_parser.dart';
import 'unified_source_domain.dart';
import 'unified_source_ingestor.dart';

class SubscriptionClassifyResult {
  /// `single_entries` | `multi_repo` | `unsupported`
  final String mode;
  final String detectedKind;
  final String summary;
  final List<ToolkitResourceEntry> entries;
  final List<Map<String, String>> multiRepos;

  const SubscriptionClassifyResult({
    required this.mode,
    required this.detectedKind,
    required this.summary,
    this.entries = const [],
    this.multiRepos = const [],
  });
}

/// 纯白盒订阅 URL 智能分类与嗅探器（零内置第三方域名/规则）
class SubscriptionUrlClassifier {
  SubscriptionUrlClassifier._();

  static const int maxDownloadBytes = 10 * 1024 * 1024;
  static const String defaultUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

  /// 判断响应正文是否为防盗链/挑战/404 HTML 错误页，避免误当成脚本或配置落盘
  static bool looksLikeHtmlErrorPage(String text) {
    final head = text.trimLeft().toLowerCase();
    final sample = head.length > 512 ? head.substring(0, 512) : head;
    return sample.startsWith('<!doctype html') ||
        sample.startsWith('<html') ||
        (sample.contains('<title>404') && sample.contains('</html>')) ||
        HikerGithubMirrorRouter.isMirrorHtmlError(text);
  }

  /// 仅按 URL 形态快速预判源类型（零网络开销）
  static String? guessKindFromUrl(String rawUrl) {
    final lower = rawUrl.trim().toLowerCase();
    if (lower.isEmpty) return null;
    final cleanPath = lower.split('?').first.split('#').first;
    final cleanNoMd5 = cleanPath.split(';md5;').first;
    if (cleanPath.endsWith('.js.md5')) return 'tvbox_cat';
    if (cleanNoMd5.endsWith('.py')) return 'tvbox_py';
    if (cleanNoMd5.endsWith('.jar')) return 'tvbox_jar';
    if (cleanNoMd5.endsWith('.m3u') || cleanNoMd5.endsWith('.m3u8')) return 'live_playlist';
    if (cleanNoMd5.endsWith('.js')) return 'tvbox_js';
    if (lower.contains('/provide/vod') || lower.contains('api.php/provide')) return 'tvbox_cms';
    return null;
  }

  /// 结合 URL 与拉取内容进行精准分类（覆盖 TVBox 单/多仓、猫源校验、Py、JS、直播、音频脚本与 CMS/T4）
  static Future<SubscriptionClassifyResult> classifyAndBuild(
    String rawUrl, {
    String rawText = '',
    List<int>? rawBytes,
    String customName = '',
    bool isLiveOnly = false,
  }) async {
    final url = rawUrl.trim();
    final guessed = isLiveOnly ? 'live_playlist' : guessKindFromUrl(url);
    final defaultTitle = customName.trim().isNotEmpty
        ? customName.trim()
        : _fallbackTitle(url);

    // 1. 强 URL 特征直判（不依赖正文）
    if (guessed == 'tvbox_cat') {
      return SubscriptionClassifyResult(
        mode: 'single_entries',
        detectedKind: 'tvbox_cat',
        summary: '已识别为 CatVod 猫源订阅：$defaultTitle',
        entries: [
          ToolkitResourceEntry(
            id: TvBoxLiveParser.stableId('tvbox_cat', url),
            kind: 'tvbox_cat',
            domain: UnifiedSourceDomain.video,
            title: defaultTitle,
            baseUrl: url,
            group: 'CatVod 猫源',
          ),
        ],
      );
    }
    if (guessed == 'tvbox_jar') {
      return SubscriptionClassifyResult(
        mode: 'single_entries',
        detectedKind: 'tvbox_jar',
        summary: '已识别为 TVBox JAR 地址：$defaultTitle',
        entries: [
          ToolkitResourceEntry(
            id: TvBoxLiveParser.stableId('tvbox_jar', url),
            kind: 'tvbox_jar',
            domain: UnifiedSourceDomain.video,
            title: defaultTitle,
            baseUrl: 'csp_custom',
            spiderUrl: url,
            group: 'TVBox JAR',
          ),
        ],
      );
    }
    if (guessed == 'tvbox_py') {
      return SubscriptionClassifyResult(
        mode: 'single_entries',
        detectedKind: 'tvbox_py',
        summary: '已识别为 Python 爬虫源：$defaultTitle',
        entries: [
          ToolkitResourceEntry(
            id: TvBoxLiveParser.stableId('tvbox_py', url),
            kind: 'tvbox_py',
            domain: UnifiedSourceDomain.video,
            title: defaultTitle,
            baseUrl: url,
            group: 'Python 源',
          ),
        ],
      );
    }

    // 2. 正文内容嗅探（JS 音频脚本 / drpy2 / 直播列表 / TVBox 单多仓 JSON）
    final text = rawText.replaceFirst('\uFEFF', '').trim();
    if (text.isNotEmpty) {
      if (guessed == 'tvbox_js' || url.toLowerCase().contains('.js')) {
        final audioMeta = AudioScriptMetadata.parse(text);
        if (audioMeta.looksLikeAudioScript) {
          final title = customName.trim().isNotEmpty
              ? customName.trim()
              : (audioMeta.name.isNotEmpty ? audioMeta.name : defaultTitle);
          return SubscriptionClassifyResult(
            mode: 'single_entries',
            detectedKind: 'audio_custom_script',
            summary: '已识别为自定义音频脚本源：$title',
            entries: [
              ToolkitResourceEntry(
                id: TvBoxLiveParser.stableId('audiosrc', '$url|$title'),
                kind: 'audio_custom_script',
                domain: UnifiedSourceDomain.audio,
                title: title,
                baseUrl: url,
                group: '音乐音源',
                scriptCode: text,
                roles: const ['audio-resolver'],
              ),
            ],
          );
        }
        if (UnifiedSourceIngestor.looksLikeDrpyOrFongMiJs(text) || guessed == 'tvbox_js') {
          return SubscriptionClassifyResult(
            mode: 'single_entries',
            detectedKind: 'tvbox_js',
            summary: '已识别为 JS 影视源（drpy2 / FongMi）：$defaultTitle',
            entries: [
              ToolkitResourceEntry(
                id: TvBoxLiveParser.stableId('tvbox_js', url),
                kind: 'tvbox_js',
                domain: UnifiedSourceDomain.video,
                title: defaultTitle,
                baseUrl: url,
                group: 'JS源',
                scriptCode: text,
                roles: const ['catalog-provider', 'searchable-source'],
              ),
            ],
          );
        }
      }

      if (isLiveOnly || guessed == 'live_playlist' || text.startsWith('#EXTM3U')) {
        final channels = TvBoxLiveParser.parseLivePlaylistText(text);
        if (channels.isNotEmpty || isLiveOnly || guessed == 'live_playlist') {
          return SubscriptionClassifyResult(
            mode: 'single_entries',
            detectedKind: 'live_playlist',
            summary: '已识别为直播列表（${channels.length} 个频道）：$defaultTitle',
            entries: [
              ToolkitResourceEntry(
                id: TvBoxLiveParser.stableId('live', url),
                kind: 'live_playlist',
                domain: UnifiedSourceDomain.video,
                title: defaultTitle,
                baseUrl: url,
                group: '直播频道',
                cachedChannels: channels,
              ),
            ],
          );
        }
      }

      try {
        final decrypted = TvBoxConfigDecryptor.decryptToJsonText(text, rawBytes: rawBytes);
        final cleaned = TvBoxLiveParser.stripJsonComments(decrypted.trim());
        final decoded = jsonDecode(cleaned);
        if (decoded is Map && decoded['urls'] is List) {
          final repos = TvBoxLiveParser.parseMultiRepoEntries(text, rawBytes: rawBytes);
          if (repos.isNotEmpty) {
            return SubscriptionClassifyResult(
              mode: 'multi_repo',
              detectedKind: 'tvbox_multi',
              summary: '检测到 TVBox 多仓订阅（${repos.length} 条线路）',
              multiRepos: repos,
            );
          }
        }
        if (TvBoxLiveParser.looksLikeTvBoxConfig(decoded)) {
          final parsed = TvBoxLiveParser.parseTvBoxConfigText(
            text,
            sourceLabel: defaultTitle,
            sourceUrl: url,
            rawBytes: rawBytes,
          );
          if (parsed.isNotEmpty) {
            return SubscriptionClassifyResult(
              mode: 'single_entries',
              detectedKind: 'tvbox_config',
              summary: '已拆解 TVBox 配置：${parsed.length} 个站点/直播',
              entries: parsed,
            );
          }
        }
      } catch (_) {}
    }

    // 3. 默认回退：CMS / T4 直连或直播地址
    final kind = guessed ?? (isLiveOnly ? 'live_playlist' : 'tvbox_cms');
    final group = kind == 'live_playlist'
        ? '直播频道'
        : kind == 'tvbox_js'
            ? 'JS源'
            : 'TVBox 影视源';
    return SubscriptionClassifyResult(
      mode: 'single_entries',
      detectedKind: kind,
      summary: '已按 ${UnifiedSourceDomain.shortLabelForKind(kind).isNotEmpty ? UnifiedSourceDomain.shortLabelForKind(kind) : kind} 接入：$defaultTitle',
      entries: [
        ToolkitResourceEntry(
          id: TvBoxLiveParser.stableId(kind, url),
          kind: kind,
          domain: UnifiedSourceDomain.video,
          title: defaultTitle,
          baseUrl: url,
          group: group,
        ),
      ],
    );
  }

  /// 拉取远程 URL 并执行智能分类（拒绝 4xx/5xx、限 10MB、支持 GitHub 镜像回退与可达性探测）
  static Future<SubscriptionClassifyResult> fetchAndClassify(
    String url,
    Dio dio, {
    String customName = '',
    bool isLiveOnly = false,
    bool probeStrongKinds = true,
  }) async {
    final cleanUrl = url.trim();
    final quick = guessKindFromUrl(cleanUrl);
    if (quick == 'tvbox_cat' || quick == 'tvbox_jar' || quick == 'tvbox_py') {
      if (probeStrongKinds) {
        final probeErr = await _probeReachable(cleanUrl.split(';md5;').first, dio);
        if (probeErr != null) {
          return SubscriptionClassifyResult(
            mode: 'unsupported',
            detectedKind: quick!,
            summary: probeErr,
          );
        }
      }
      return classifyAndBuild(cleanUrl, customName: customName, isLiveOnly: isLiveOnly);
    }
    final fetched = await _downloadBytesSafely(cleanUrl, dio);
    if (fetched.error != null) {
      return SubscriptionClassifyResult(
        mode: 'unsupported',
        detectedKind: quick ?? 'unknown',
        summary: fetched.error!,
      );
    }
    final bytes = fetched.bytes!;
    final text = utf8.decode(bytes, allowMalformed: true);
    if ((quick == 'tvbox_js' || quick == 'live_playlist') && looksLikeHtmlErrorPage(text)) {
      return SubscriptionClassifyResult(
        mode: 'unsupported',
        detectedKind: quick!,
        summary: '目标地址返回了 HTML 网页/验证页，而非有效脚本或列表',
      );
    }
    if (quick == null && looksLikeHtmlErrorPage(text)) {
      return const SubscriptionClassifyResult(
        mode: 'unsupported',
        detectedKind: 'unknown',
        summary: '目标地址返回了 HTML 网页而非 TVBox JSON 或采集接口',
      );
    }
    return classifyAndBuild(
      cleanUrl,
      rawText: text,
      rawBytes: bytes,
      customName: customName,
      isLiveOnly: isLiveOnly,
    );
  }

  static Future<String?> _probeReachable(String url, Dio dio) async {
    try {
      final resp = await dio.head<void>(
        url,
        options: Options(
          headers: const {'User-Agent': defaultUserAgent},
          sendTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
          validateStatus: (code) => code != null && code < 600,
        ),
      );
      final code = resp.statusCode ?? 0;
      if (code >= 200 && code < 400) return null;
      if (code == 405 || code == 403 || code == 0) {
        final rangeResp = await dio.get<List<int>>(
          url,
          options: Options(
            headers: const {'User-Agent': defaultUserAgent, 'Range': 'bytes=0-0'},
            responseType: ResponseType.bytes,
            sendTimeout: const Duration(seconds: 8),
            receiveTimeout: const Duration(seconds: 8),
            validateStatus: (c) => c != null && c < 600,
          ),
        );
        final rc = rangeResp.statusCode ?? 0;
        if (rc >= 200 && rc < 400) return null;
        return '订阅地址不可达（HTTP $rc）';
      }
      return '订阅地址不可达（HTTP $code）';
    } catch (e) {
      return '订阅地址连接失败：$e';
    }
  }

  static Future<({List<int>? bytes, String? error})> _downloadBytesSafely(
    String url,
    Dio dio,
  ) async {
    final candidates = HikerGithubMirrorRouter.isGithubUrl(url)
        ? HikerGithubMirrorRouter.buildCandidateUrls(url)
        : <String>[url];
    String lastErr = '下载失败';
    for (final candidate in candidates) {
      try {
        final resp = await dio.get<ResponseBody>(
          candidate,
          options: Options(
            responseType: ResponseType.stream,
            headers: const {'User-Agent': defaultUserAgent},
            sendTimeout: const Duration(seconds: 12),
            receiveTimeout: const Duration(seconds: 20),
            validateStatus: (code) => code != null && code < 600,
          ),
        );
        final code = resp.statusCode ?? 0;
        if (code < 200 || code >= 400) {
          lastErr = '订阅地址返回错误（HTTP $code）';
          HikerGithubMirrorRouter.markFailed(candidate);
          continue;
        }
        final cl = int.tryParse(resp.headers.value('content-length') ?? '') ?? 0;
        if (cl > maxDownloadBytes) {
          return (bytes: null, error: '订阅响应体过大（>${maxDownloadBytes ~/ (1024 * 1024)}MB），已中止读取');
        }
        final body = resp.data;
        if (body == null) {
          lastErr = '订阅响应体为空';
          continue;
        }
        final chunks = <int>[];
        await for (final chunk in body.stream) {
          if (chunks.length + chunk.length > maxDownloadBytes) {
            return (bytes: null, error: '订阅响应体超过 10MB 上限，已中止读取');
          }
          chunks.addAll(chunk);
        }
        if (chunks.isEmpty) {
          lastErr = '订阅响应体为空';
          continue;
        }
        HikerGithubMirrorRouter.rememberWinner(candidate);
        return (bytes: chunks, error: null);
      } catch (e) {
        HikerGithubMirrorRouter.markFailed(candidate);
        lastErr = '拉取订阅失败：$e';
      }
    }
    return (bytes: null, error: lastErr);
  }

  static String _fallbackTitle(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return '自定义源';
    final seg = uri.pathSegments.isNotEmpty ? uri.pathSegments.last.split(';').first : '';
    final base = seg.isNotEmpty ? p.basenameWithoutExtension(seg) : '';
    return base.isNotEmpty ? base : (uri.host.isNotEmpty ? uri.host : '自定义源');
  }
}
