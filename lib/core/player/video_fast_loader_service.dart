import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../network/http_client.dart';
import '../router/hiker_action_parser.dart';
import '../database/app_database.dart';
import '../engine/js_engine.dart';
import 'm3u8_quality_service.dart';

/// 多线路并发赛跑胜出者模型
class MultiLineRaceWinner {
  final String playUrl;
  final String lineName;
  final Map<String, String> headers;
  final List<M3u8Track> candidateTracks;
  final bool isMultiLine;

  const MultiLineRaceWinner({
    required this.playUrl,
    required this.lineName,
    this.headers = const {},
    this.candidateTracks = const [],
    this.isMultiLine = false,
  });
}

/// 移动端视频秒播加速与多线路并发赛马服务 (VideoFastLoaderService)
/// 
/// 核心对标「动漫共和国」等客户端秒播能力：
/// 1. 多线路并发赛马 (Line Racing / Happy Eyeballs): 并发阶梯探测候选线路首包/首片，胜出者秒起播；
/// 2. 多线程切片并行预热 (Parallel Segment Prewarming): M3U8 首序分片并发拉取预热，杜绝起播卡顿；
/// 3. 静默熔断与非阻塞降级: 遇超时或错误自动平滑降级，确保播放主流程 100% 稳定。
class VideoFastLoaderService {
  static final VideoFastLoaderService instance = VideoFastLoaderService._init();

  VideoFastLoaderService._init();

  Dio get _dio => AppHttpClient.instance.dio;

  static bool hasSensitiveAuthToken(String url) {
    final lower = url.toLowerCase();
    return lower.contains('auth_key=') ||
        lower.contains('token=') ||
        lower.contains('sign=') ||
        lower.contains('wssecret=') ||
        lower.contains('expires=') ||
        lower.contains('key=');
  }

  /// 针对多线路/多画质轨道执行并发赛马，返回响应最快的最佳轨道
  Future<M3u8Track> raceFastestTrack(
    List<M3u8Track> tracks, {
    int staggerIntervalMs = 50,
    int maxTimeoutMs = 1500,
  }) async {
    if (tracks.isEmpty) {
      throw ArgumentError('tracks 列表不能为空');
    }
    if (tracks.length == 1) {
      return tracks.first;
    }

    // 过滤掉已被标记为停运或恶意假源的线路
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

    // 含有短效/一次性防盗链鉴权参数的链接直接返回默认首选线路，防止被提前消耗
    if (validTracks.any((t) => hasSensitiveAuthToken(t.url))) {
      return validTracks.first;
    }

    final completer = Completer<M3u8Track>();
    final List<CancelToken> cancelTokens = [];
    final List<Timer> staggerTimers = [];

    void completeWinner(M3u8Track winner) {
      if (!completer.isCompleted) {
        completer.complete(winner);
        for (final t in staggerTimers) {
          t.cancel();
        }
        for (final token in cancelTokens) {
          if (!token.isCancelled) {
            token.cancel('fast_loader_winner_selected');
          }
        }
      }
    }

    for (int i = 0; i < validTracks.length; i++) {
      final track = validTracks[i];
      final cancelToken = CancelToken();
      cancelTokens.add(cancelToken);

      final delayMs = i * staggerIntervalMs;
      final timer = Timer(Duration(milliseconds: delayMs), () async {
        if (completer.isCompleted) return;

        final extracted = HikerActionParser.extractUrlAndHeaders(
          track.url,
          initialHeaders: track.headers.isNotEmpty ? track.headers : null,
        );
        final targetUrl = extracted.url;

        // 本地文件直接秒判胜出
        if (!targetUrl.startsWith('http://') && !targetUrl.startsWith('https://')) {
          completeWinner(track);
          return;
        }

        try {
          final headers = <String, dynamic>{
            ...?extracted.headers.isNotEmpty ? extracted.headers : null,
            'Range': 'bytes=0-1024',
          };

          final response = await _dio.get<List<int>>(
            targetUrl,
            options: Options(
              headers: headers,
              responseType: ResponseType.bytes,
              sendTimeout: const Duration(milliseconds: 1400),
              receiveTimeout: const Duration(milliseconds: 1400),
              validateStatus: (status) => status != null && status >= 200 && status < 400,
            ),
            cancelToken: cancelToken,
          );

          if (completer.isCompleted) return;

          final statusCode = response.statusCode ?? 0;
          if (statusCode == 200 || statusCode == 206) {
            final data = response.data;
            if (data != null && data.isNotEmpty) {
              final preview = String.fromCharCodes(data.take(128));
              if (!preview.contains('404 Not Found') &&
                  !preview.contains('Error') &&
                  !preview.contains('AccessDenied')) {
                completeWinner(track);
                return;
              }
            }
          }
        } catch (_) {}
      });

      staggerTimers.add(timer);
    }

    return completer.future.timeout(
      Duration(milliseconds: maxTimeoutMs),
      onTimeout: () {
        for (final t in staggerTimers) {
          t.cancel();
        }
        for (final token in cancelTokens) {
          if (!token.isCancelled) token.cancel('fast_loader_timeout');
        }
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
    int maxConcurrentLines = 4,
    int staggerIntervalMs = 40,
    int overallTimeoutMs = 2600,
  }) async {
    final entries = HikerActionParser.parsePlaybackPayload(rawPlayUrl);
    if (entries.isEmpty) {
      final clean = HikerActionParser.extractUrlAndHeaders(rawPlayUrl);
      return MultiLineRaceWinner(
        playUrl: clean.url,
        lineName: '默认线路',
        headers: clean.headers,
        candidateTracks: [
          M3u8Track(
            label: '默认线路',
            url: clean.url,
            bandwidth: 0,
            isDefault: true,
            headers: clean.headers,
          ),
        ],
        isMultiLine: false,
      );
    }

    if (entries.length == 1) {
      final single = entries.first;
      return MultiLineRaceWinner(
        playUrl: single.url,
        lineName: single.label,
        headers: single.headers,
        candidateTracks: [
          M3u8Track(
            label: single.label,
            url: single.url,
            bandwidth: 0,
            isDefault: true,
            headers: single.headers,
          ),
        ],
        isMultiLine: false,
      );
    }

    // 存在多条可用线路：启动并发赛跑
    final racingTargets = entries.take(maxConcurrentLines).toList();
    final completer = Completer<MultiLineRaceWinner>();
    final List<CancelToken> cancelTokens = [];
    final List<Timer> staggerTimers = [];

    final allTracks = entries.map((e) {
      return M3u8Track(
        label: e.label,
        url: e.url,
        bandwidth: 0,
        isDefault: false,
        headers: e.headers,
      );
    }).toList();

    void finishWinner(HikerPlaybackEntry winningEntry, String resolvedStreamUrl, Map<String, String> headers) {
      if (!completer.isCompleted) {
        final tracks = allTracks.map((t) {
          final isWin = t.label == winningEntry.label || t.url == winningEntry.url;
          return M3u8Track(
            label: t.label,
            url: isWin ? resolvedStreamUrl : t.url,
            bandwidth: t.bandwidth,
            isDefault: isWin,
            headers: isWin ? headers : t.headers,
          );
        }).toList();

        completer.complete(MultiLineRaceWinner(
          playUrl: resolvedStreamUrl,
          lineName: winningEntry.label,
          headers: headers,
          candidateTracks: tracks,
          isMultiLine: true,
        ));

        for (final t in staggerTimers) {
          t.cancel();
        }
        for (final c in cancelTokens) {
          if (!c.isCancelled) c.cancel('line_race_winner_found');
        }
      }
    }

    for (int i = 0; i < racingTargets.length; i++) {
      final entry = racingTargets[i];
      final cancelToken = CancelToken();
      cancelTokens.add(cancelToken);

      final timer = Timer(Duration(milliseconds: i * staggerIntervalMs), () async {
        if (completer.isCompleted) return;

        try {
          String candidateUrl = entry.url.trim();
          Map<String, String> candidateHeaders = Map<String, String>.from(entry.headers);

          // 1. 若含有 @lazyRule / lazyRule= 脚本，尝试执行求值
          final scriptAction = HikerActionParser.parseScriptAction(candidateUrl);
          if (scriptAction != null && ruleTitle != null) {
            final rule = await AppDatabase.instance.getRuleByTitle(ruleTitle);
            if (rule != null) {
              final engine = HikerJsEngine(rule: rule);
              await engine.initSandbox(
                currentUrl: detailUrl ?? rule.url,
                page: 1,
                input: scriptAction.baseUrl != 'hiker://empty' ? scriptAction.baseUrl : '',
              );
              final items = await engine.executeCode('js:${scriptAction.code}');
              engine.dispose();
              if (items.isNotEmpty) {
                final validItems = items.where((it) => it.url != null && it.url!.isNotEmpty).toList();
                if (validItems.isNotEmpty) {
                  candidateUrl = validItems.first.url!.trim();
                }
              }
            }
          }

          if (completer.isCompleted) return;

          // 2. 剥离 video:// 等前缀
          if (candidateUrl.startsWith('video://')) {
            candidateUrl = candidateUrl.substring('video://'.length);
          }
          if (candidateUrl.startsWith('hiker://video')) {
            final u = Uri.tryParse(candidateUrl.startsWith('http') ? candidateUrl : 'http://mock$candidateUrl');
            candidateUrl = u?.queryParameters['url'] ?? candidateUrl.substring('hiker://video'.length);
          }

          final extracted = HikerActionParser.extractUrlAndHeaders(candidateUrl, initialHeaders: candidateHeaders);
          final finalUrl = extracted.url.trim();
          if (finalUrl.isEmpty) return;

          // 3. 探查流有效性
          if (!finalUrl.startsWith('http://') && !finalUrl.startsWith('https://')) {
            finishWinner(entry, finalUrl, extracted.headers);
            return;
          }

          if (hasSensitiveAuthToken(finalUrl)) {
            finishWinner(entry, finalUrl, extracted.headers);
            return;
          }

          // 发送 HTTP Range 探测 (1KB)
          try {
            final response = await _dio.get<List<int>>(
              finalUrl,
              options: Options(
                headers: {
                  ...?extracted.headers.isNotEmpty ? extracted.headers : null,
                  'Range': 'bytes=0-1024',
                },
                responseType: ResponseType.bytes,
                sendTimeout: const Duration(milliseconds: 1400),
                receiveTimeout: const Duration(milliseconds: 1400),
                validateStatus: (s) => s != null && s >= 200 && s < 400,
              ),
              cancelToken: cancelToken,
            );

            if (completer.isCompleted) return;

            final status = response.statusCode ?? 0;
            if (status == 200 || status == 206) {
              final data = response.data;
              if (data != null && data.isNotEmpty) {
                final preview = String.fromCharCodes(data.take(128));
                if (!preview.contains('404 Not Found') &&
                    !preview.contains('Error') &&
                    !preview.contains('AccessDenied')) {
                  finishWinner(entry, finalUrl, extracted.headers);
                  return;
                }
              }
            }
          } catch (_) {}

          // 探针失败但 URL 包含 .m3u8/.mp4，亦可作为备用兜底胜出
          if (finalUrl.contains('.m3u8') || finalUrl.contains('.mp4')) {
            finishWinner(entry, finalUrl, extracted.headers);
          }
        } catch (_) {}
      });

      staggerTimers.add(timer);
    }

    // 超时安全降级
    return completer.future.timeout(
      Duration(milliseconds: overallTimeoutMs),
      onTimeout: () {
        for (final t in staggerTimers) {
          t.cancel();
        }
        for (final c in cancelTokens) {
          if (!c.isCancelled) c.cancel('line_race_timeout');
        }
        final fallback = entries.first;
        final clean = HikerActionParser.extractUrlAndHeaders(fallback.url, initialHeaders: fallback.headers);
        return MultiLineRaceWinner(
          playUrl: clean.url,
          lineName: fallback.label,
          headers: clean.headers,
          candidateTracks: allTracks,
          isMultiLine: true,
        );
      },
    );
  }

  /// 异步并发预拉取 M3U8 前序分片 (Prewarm)，利用 TCP Keep-Alive 和 CDN 边缘就绪加速首帧
  Future<void> prewarmM3u8Segments(
    String m3u8Url, {
    Map<String, String>? headers,
    int segmentCount = 2,
  }) async {
    final extracted = HikerActionParser.extractUrlAndHeaders(m3u8Url, initialHeaders: headers);
    final targetUrl = extracted.url;

    if (!targetUrl.startsWith('http://') && !targetUrl.startsWith('https://')) {
      return;
    }
    if (!targetUrl.contains('.m3u8') && !targetUrl.contains('/hls/')) {
      return;
    }
    if (hasSensitiveAuthToken(targetUrl)) {
      return;
    }

    try {
      final m3u8Text = await AppHttpClient.instance.fetchText(
        targetUrl,
        headers: extracted.headers.isNotEmpty ? extracted.headers : null,
        timeoutMs: 2000,
        silent: true,
      );

      if (m3u8Text.isEmpty) return;

      final lines = m3u8Text.split(RegExp(r'\r?\n'));
      final List<String> segmentUrls = [];
      final baseUri = Uri.parse(targetUrl);

      for (final line in lines) {
        final trimmed = line.trim();
        if (trimmed.isEmpty || trimmed.startsWith('#')) continue;

        try {
          final segUri = baseUri.resolve(trimmed);
          segmentUrls.add(segUri.toString());
          if (segmentUrls.length >= segmentCount) break;
        } catch (_) {}
      }

      if (segmentUrls.isEmpty) return;

      await Future.wait(
        segmentUrls.map((segUrl) async {
          try {
            await _dio.get<List<int>>(
              segUrl,
              options: Options(
                headers: {
                  ...?extracted.headers.isNotEmpty ? extracted.headers : null,
                  'Range': 'bytes=0-65536',
                },
                responseType: ResponseType.bytes,
                sendTimeout: const Duration(milliseconds: 2500),
                receiveTimeout: const Duration(milliseconds: 2500),
                validateStatus: (status) => status != null && status >= 200 && status < 400,
              ),
            );
          } catch (_) {}
        }),
      );
    } catch (e) {
      debugPrint('[VideoFastLoaderService] prewarmM3u8Segments 静默忽略: $e');
    }
  }
}
