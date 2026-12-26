import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../network/http_client.dart';
import '../router/hiker_action_parser.dart';
import 'local_media_proxy_fast_range_helper.dart';
import 'local_media_proxy_relay_cache.dart';
import 'local_media_proxy_service.dart';
import 'm3u8_quality_service.dart';
import 'multi_line_racing_engine.dart';
import 'player_stall_watchdog.dart';
import 'racing_quality_policy.dart';
import 'streaming/hls_ad_probe_helper.dart';
export 'multi_line_racing_engine.dart' show MultiLineRaceWinner;


/// 移动端视频秒播加速与多线路并发赛马服务 (VideoFastLoaderService)
/// 
/// 核心对标「动漫共和国」等客户端秒播能力：
/// 1. 多线路并发赛马 (Line Racing / Happy Eyeballs): 并发阶梯探测候选线路首包/首片，胜出者秒起播；
/// 2. 多线程切片并行预热 (Parallel Segment Prewarming): M3U8 首序分片并发拉取预热，杜绝起播卡顿；
/// 3. 静默熔断与非阻塞降级: 遇超时或错误自动平滑降级，确保播放主流程 100% 稳定。
class VideoFastLoaderService {
  static final VideoFastLoaderService instance = VideoFastLoaderService._init();

  VideoFastLoaderService._init();

  Dio get _dio => AppHttpClient.instance.directDio;
  final Set<String> _prefetchedSeams = {};
  final Set<String> _inFlightSeams = {};

  static bool hasSensitiveAuthToken(String url) =>
      MultiLineRacingEngine.hasSensitiveAuthToken(url);

  /// 针对多线路/多画质轨道执行多线程并发赛马，优先高画质且响应最快者即刻胜出
  Future<M3u8Track> raceFastestTrack(
    List<M3u8Track> tracks, {
    int staggerIntervalMs = 0,
    int maxTimeoutMs = 1500,
  }) async {
    if (tracks.isEmpty) {
      throw ArgumentError('tracks 列表不能为空');
    }
    if (tracks.length == 1) {
      return tracks.first;
    }

    // 过滤掉已被标记为停运或恶意假源的线路，并按画质由高到低排好首发顺位
    final validTracks = tracks.where((t) {
      final clean = HikerActionParser.extractUrlAndHeaders(t.url).url;
      return clean.isNotEmpty && !M3u8QualityService.instance.isBlockedOrDecommissioned(clean);
    }).toList();

    if (validTracks.isEmpty) {
      return tracks.first;
    }
    if (validTracks.length == 1) {
      return validTracks.first;
    }

    // 含有短效/一次性防盗链鉴权参数的链接直接返回画质最高的首选线路，防止被提前消耗
    validTracks.sort((a, b) => RacingQualityPolicy.scoreCandidateQuality(
          label: b.label,
          url: b.url,
          bandwidth: b.bandwidth,
        ).compareTo(RacingQualityPolicy.scoreCandidateQuality(
          label: a.label,
          url: a.url,
          bandwidth: a.bandwidth,
        )));
    if (validTracks.any((t) => hasSensitiveAuthToken(t.url))) {
      return validTracks.first;
    }

    final completer = Completer<M3u8Track>();
    final List<CancelToken> cancelTokens = [];
    final List<Timer> staggerTimers = [];
    late final RaceQualityArbiter<M3u8Track> arbiter;

    void cleanupPending() {
      for (final t in staggerTimers) {
        t.cancel();
      }
      for (final token in cancelTokens) {
        if (!token.isCancelled) token.cancel('fast_loader_winner_selected');
      }
      arbiter.dispose();
    }

    arbiter = RaceQualityArbiter<M3u8Track>(
      graceWindowMs: 200,
      onWinner: (winner) {
        if (!completer.isCompleted) {
          completer.complete(winner);
          cleanupPending();
        }
      },
      onAllFailed: () {
        if (!completer.isCompleted) {
          completer.complete(validTracks.first);
          cleanupPending();
        }
      },
    );

    final slotIndices = <int>[
      for (int i = 0; i < validTracks.length; i++)
        arbiter.addCandidate(
          validTracks[i],
          RacingQualityPolicy.scoreCandidateQuality(
            label: validTracks[i].label,
            url: validTracks[i].url,
            rankIndex: i,
            bandwidth: validTracks[i].bandwidth,
          ),
        ),
    ];
    arbiter.sealCandidates();

    for (int i = 0; i < validTracks.length; i++) {
      final track = validTracks[i];
      final slotIdx = slotIndices[i];
      final cancelToken = CancelToken();
      cancelTokens.add(cancelToken);

      Future<void> probeTrack() async {
        if (completer.isCompleted || cancelToken.isCancelled) return;

        final extracted = HikerActionParser.extractUrlAndHeaders(
          track.url,
          initialHeaders: track.headers.isNotEmpty ? track.headers : null,
        );
        final targetUrl = extracted.url;

        // 本地文件直接秒判胜出
        if (!targetUrl.startsWith('http://') && !targetUrl.startsWith('https://')) {
          arbiter.markSuccess(slotIdx);
          return;
        }

        try {
          final res = await RacingQualityPolicy.probeHttpStream(
            _dio,
            targetUrl,
            extracted.headers,
            cancelToken,
          );

          if (completer.isCompleted || cancelToken.isCancelled) return;

          if (RacingQualityPolicy.isValidMediaProbeResponse(
            res.statusCode,
            res.data,
            contentType: res.contentType,
          )) {
            arbiter.markSuccess(slotIdx);
          } else {
            arbiter.markFailed(slotIdx);
          }
        } catch (_) {
          arbiter.markFailed(slotIdx);
        }
      }

      if (staggerIntervalMs <= 0) {
        unawaited(probeTrack());
      } else {
        staggerTimers.add(Timer(Duration(milliseconds: i * staggerIntervalMs), probeTrack));
      }
    }

    return completer.future.timeout(
      Duration(milliseconds: maxTimeoutMs),
      onTimeout: () {
        cleanupPending();
        return validTracks.first;
      },
    );
  }

  /// 多线路并发求值与秒播赛跑 (支持包含 @lazyRule 的海阔视界多线路融合载荷)
  /// 
  /// 阶梯并发对前 N 条线路执行 Lazy 求值与流有效性探测，谁最先产出可用流谁立即胜出秒播
  Future<MultiLineRaceWinner> raceMultiLinePlayback({
    required String rawPlayUrl,
    String? ruleTitle,
    String? detailUrl,
    int maxConcurrentLines = 8,
    int staggerIntervalMs = 0,
    int overallTimeoutMs = 3500,
  }) {
    return MultiLineRacingEngine.instance.raceMultiLinePlayback(
      rawPlayUrl: rawPlayUrl,
      ruleTitle: ruleTitle,
      detailUrl: detailUrl,
      maxConcurrentLines: maxConcurrentLines,
      staggerIntervalMs: staggerIntervalMs,
      overallTimeoutMs: overallTimeoutMs,
    );
  }

  /// 异步并发预拉取 M3U8 前序分片 (Prewarm)，利用 TCP Keep-Alive 和 CDN 边缘就绪加速首帧
  Future<void> prewarmM3u8Segments(
    String m3u8Url, {
    Map<String, String>? headers,
    int segmentCount = 2,
    Future<void>? cancelled,
  }) async {
    final extracted = HikerActionParser.extractUrlAndHeaders(m3u8Url, initialHeaders: headers);
    final targetUrl = extracted.url;

    if (!targetUrl.startsWith('http://') && !targetUrl.startsWith('https://')) {
      return;
    }
    if (!targetUrl.contains('.m3u8') && !targetUrl.contains('/hls/')) {
      return;
    }
    if (hasSensitiveAuthToken(targetUrl) || PlayerStallWatchdog.isLikelyLiveUrl(targetUrl)) {
      return;
    }

    if (LocalMediaProxyRelayCache.normalizeKey(targetUrl) != targetUrl) {
      return;
    }

    final cancelToken = CancelToken();
    var isAborted = false;
    cancelled?.then((_) {
      isAborted = true;
      if (!cancelToken.isCancelled) {
        cancelToken.cancel('prewarm_cancelled');
      }
    }, onError: (_) {
      isAborted = true;
      if (!cancelToken.isCancelled) {
        cancelToken.cancel('prewarm_cancelled');
      }
    });

    try {
      if (isAborted) return;
      final manifestResp = await _dio.get<String>(
        targetUrl,
        cancelToken: cancelToken,
        options: Options(
          headers: extracted.headers.isNotEmpty ? extracted.headers : null,
          responseType: ResponseType.plain,
          sendTimeout: const Duration(milliseconds: 2000),
          receiveTimeout: const Duration(milliseconds: 2000),
          validateStatus: (status) => status != null && status >= 200 && status < 400,
        ),
      );
      final m3u8Text = manifestResp.data ?? '';

      if (isAborted || m3u8Text.isEmpty || !m3u8Text.contains('#EXTM3U')) return;
      var effectiveUrl = targetUrl;
      var effectiveText = m3u8Text;
      if (m3u8Text.contains('#EXT-X-STREAM-INF')) {
        final variantUrl = pickBestVariantFromMaster(m3u8Text, Uri.parse(targetUrl));
        if (variantUrl == null || variantUrl == targetUrl) return;
        HlsAdProbeHelper.recordMasterVariant(targetUrl, variantUrl);
        final vResp = await _dio.get<String>(
          variantUrl,
          cancelToken: cancelToken,
          options: Options(
            headers: extracted.headers.isNotEmpty ? extracted.headers : null,
            responseType: ResponseType.plain,
            sendTimeout: const Duration(milliseconds: 2000),
            receiveTimeout: const Duration(milliseconds: 2000),
            validateStatus: (status) => status != null && status >= 200 && status < 400,
          ),
        );
        final vText = vResp.data ?? '';
        if (isAborted || vText.isEmpty || !vText.contains('#EXTM3U') || vText.contains('#EXT-X-STREAM-INF')) return;
        effectiveUrl = variantUrl;
        effectiveText = vText;
      }
      if (effectiveText.contains('#EXT-X-MEDIA-SEQUENCE') && !effectiveText.contains('#EXT-X-ENDLIST')) return;

      final upstreamM3u8 = LocalMediaProxyRelayCache.normalizeKey(effectiveUrl);
      if (upstreamM3u8 == effectiveUrl) {
        LocalMediaProxyRelayCache.put(
          url: effectiveUrl,
          bytes: Uint8List.fromList(utf8.encode(effectiveText)),
          contentType: 'application/vnd.apple.mpegurl; charset=utf-8',
        );
      }

      // 提前预判中插广告并预热无缝清洗缓存（与代理层共用单飞与 0ms LRU）
      final cleanedFuture = HlsAdProbeHelper.cleanWithImplicitAdProbe(
        effectiveUrl,
        effectiveText,
        fetchHead: (u) => LocalMediaProxyService.instance.fetchSegmentHead(u, headers: extracted.headers),
      );
      unawaited(cleanedFuture.catchError((_) => effectiveText));

      final lines = effectiveText.split(RegExp(r'\r?\n'));
      final List<String> segmentUrls = [];
      final baseUri = Uri.parse(effectiveUrl);

      for (final line in lines) {
        final trimmed = line.trim();
        if (trimmed.isEmpty || trimmed.startsWith('#')) continue;

        try {
          final segUri = baseUri.resolve(trimmed);
          segmentUrls.add(segUri.toString());
          if (segmentUrls.length >= segmentCount) break;
        } catch (_) {}
      }

      if (isAborted || segmentUrls.isEmpty) return;

      await Future.wait(
        segmentUrls.map((segUrl) async {
          if (isAborted || cancelToken.isCancelled) return;
          try {
            final segResp = await _dio.get<List<int>>(
              segUrl,
              cancelToken: cancelToken,
              options: Options(
                headers: {
                  ...?extracted.headers.isNotEmpty ? extracted.headers : null,
                  'Range': 'bytes=0-${LocalMediaProxyRelayCache.maxEntryBytes - 1}',
                },
                responseType: ResponseType.bytes,
                sendTimeout: const Duration(milliseconds: 2500),
                receiveTimeout: const Duration(milliseconds: 2500),
                validateStatus: (status) => status != null && status >= 200 && status < 400,
              ),
            );
            final body = segResp.data;
            final status = segResp.statusCode ?? 0;
            final upstreamSeg = LocalMediaProxyRelayCache.normalizeKey(segUrl);
            if (body != null &&
                body.isNotEmpty &&
                body.length <= LocalMediaProxyRelayCache.maxEntryBytes &&
                upstreamSeg == segUrl) {
              var isComplete = status == 200;
              if (status == 206) {
                final cr = LocalMediaProxyFastRangeHelper.parseContentRangeHeader(
                  segResp.headers.value('content-range'),
                );
                isComplete = cr != null && cr.start == 0 && cr.total != null && cr.end == cr.total! - 1;
              }
              if (isComplete) {
                LocalMediaProxyRelayCache.put(
                  url: segUrl,
                  bytes: Uint8List.fromList(body),
                  contentType: segResp.headers.value('content-type') ?? 'video/mp2t',
                );
              }
            }
          } catch (_) {}
        }),
      );
    } catch (e) {
      debugPrint('[VideoFastLoaderService] prewarmM3u8Segments 静默忽略: $e');
    }
  }

  /// 从 Master Playlist 选出最高带宽变体子清单（与播放器 `hls-bitrate=max` 对齐）
  static String? pickBestVariantFromMaster(String masterText, Uri baseUri) {
    final lines = masterText.split(RegExp(r'\r?\n'));
    var bestBw = -1;
    String? bestUrl;
    int? pendingBw;
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXT-X-STREAM-INF:')) {
        final m = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
        pendingBw = int.tryParse(m?.group(1) ?? '') ?? 0;
        continue;
      }
      if (line.startsWith('#')) continue;
      if (pendingBw != null) {
        try {
          final resolved = baseUri.resolve(line).toString();
          if (pendingBw > bestBw) {
            bestBw = pendingBw;
            bestUrl = resolved;
          }
        } catch (_) {}
        pendingBw = null;
      }
    }
    return bestUrl;
  }

  /// 临近已识别的中插广告接缝（提前 45s）静默预取接缝后首个正片分片至内存接力池，消除跳过瞬间缓冲
  void prefetchUpcomingAdSeam(
    String rawM3u8Url, {
    required Duration position,
    Map<String, String>? headers,
  }) {
    final upstreamUrl = LocalMediaProxyRelayCache.normalizeKey(rawM3u8Url);
    if (upstreamUrl.isEmpty) return;
    final seams = HlsAdProbeHelper.getSeamPlan(upstreamUrl);
    if (seams.isEmpty) return;
    final posSec = position.inMilliseconds / 1000.0;
    for (final seam in seams) {
      if (posSec < seam.atSec - 45.0 || posSec > seam.atSec + 2.0) continue;
      final key = '$upstreamUrl|${seam.atSec.toStringAsFixed(1)}';
      if (_prefetchedSeams.contains(key) || _inFlightSeams.contains(key)) continue;
      if (_prefetchedSeams.length > 64) _prefetchedSeams.clear();
      _inFlightSeams.add(key);
      unawaited(_fetchSeamSegments(key, seam.segmentUrls, headers));
    }
  }

  Future<void> _fetchSeamSegments(
    String key,
    List<String> segmentUrls,
    Map<String, String>? headers,
  ) async {
    try {
      var warmedAny = false;
      for (final segUrl in segmentUrls) {
        if (hasSensitiveAuthToken(segUrl)) continue;
        final resp = await _dio.get<List<int>>(
          segUrl,
          options: Options(
            headers: {
              ...?headers != null && headers.isNotEmpty ? headers : null,
              'Range': 'bytes=0-${LocalMediaProxyRelayCache.maxEntryBytes - 1}',
            },
            responseType: ResponseType.bytes,
            sendTimeout: const Duration(milliseconds: 3000),
            receiveTimeout: const Duration(milliseconds: 4000),
            validateStatus: (s) => s != null && s >= 200 && s < 400,
          ),
        );
        final body = resp.data;
        final status = resp.statusCode ?? 0;
        if (body != null && body.isNotEmpty && body.length <= LocalMediaProxyRelayCache.maxEntryBytes) {
          var isComplete = status == 200;
          if (status == 206) {
            final cr = LocalMediaProxyFastRangeHelper.parseContentRangeHeader(resp.headers.value('content-range'));
            isComplete = cr != null && cr.start == 0 && cr.total != null && cr.end == cr.total! - 1;
          }
          if (isComplete) {
            LocalMediaProxyRelayCache.put(
              url: segUrl,
              bytes: Uint8List.fromList(body),
              contentType: resp.headers.value('content-type') ?? 'video/mp2t',
              ttl: const Duration(seconds: 60),
            );
            warmedAny = true;
          }
        }
      }
      if (warmedAny) {
        _prefetchedSeams.add(key);
        debugPrint('[VideoFastLoaderService] 已预热广告接缝正片分片: $key (${segmentUrls.length}片)');
      }
    } catch (_) {
    } finally {
      _inFlightSeams.remove(key);
    }
  }
}
