import 'dart:async';
import 'package:dio/dio.dart';
import '../network/http_client.dart';
import '../router/hiker_action_parser.dart';
import 'hiker_media_action.dart';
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

  /// 是否已直接产出可起播直链（非未求值脚本/lazyRule），可直接短路起播免除重复解析
  bool get isDirectlyPlayable {
    final trimmed = playUrl.trim();
    return isMultiLine && trimmed.isNotEmpty && !needsHikerVideoResolution(trimmed);
  }
}

/// 高并发多线路秒播赛马调度引擎 (MultiLineRacingEngine)
///
/// 专职负责：
/// 1. 提取当前选集的主源与所有备选线路；
/// 2. 阶梯异步并发发起求值与网络流探针 (Range 0-1024)；
/// 3. 首包率先就绪瞬间裁定胜出，秒播起播；
/// 4. 瞬间向其余所有线路发送 CancelToken 掐断信号，零冗余开销；
/// 5. 全局超时平滑降级，确保 100% 播放兜底。
class MultiLineRacingEngine {
  static final MultiLineRacingEngine instance = MultiLineRacingEngine._init();
  MultiLineRacingEngine._init();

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

  /// 多线路并发求值与秒播赛跑 (支持包含 @lazyRule 的海阔视界多线路融合载荷)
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
        if (completer.isCompleted || cancelToken.isCancelled) return;

        try {
          String candidateUrl = entry.url.trim();
          Map<String, String> candidateHeaders = Map<String, String>.from(entry.headers);

          final resolved = await resolveHikerMediaAction(
            candidateUrl,
            ruleTitle: ruleTitle,
            detailUrl: detailUrl,
          );
          if (resolved == null || completer.isCompleted || cancelToken.isCancelled) return;

          final resolvedEntries = HikerActionParser.parsePlaybackPayload(resolved);
          if (resolvedEntries.isEmpty) {
            candidateUrl = resolved;
          } else {
            candidateUrl = resolvedEntries.first.url;
            candidateHeaders.addAll(resolvedEntries.first.headers);
          }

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

          // 本地文件或敏感 Token 直接判定胜出秒播
          if (!finalUrl.startsWith('http://') && !finalUrl.startsWith('https://')) {
            finishWinner(entry, finalUrl, extracted.headers);
            return;
          }
          if (hasSensitiveAuthToken(finalUrl)) {
            finishWinner(entry, finalUrl, extracted.headers);
            return;
          }

          // HTTP Range 0-1024 探针
          final response = await _dio.get<List<int>>(
            finalUrl,
            options: Options(
              headers: {
                ...extracted.headers,
                'Range': 'bytes=0-1024',
              },
              responseType: ResponseType.bytes,
              sendTimeout: const Duration(milliseconds: 1400),
              receiveTimeout: const Duration(milliseconds: 1400),
              validateStatus: (status) => status != null && status >= 200 && status < 400,
            ),
            cancelToken: cancelToken,
          );

          if (completer.isCompleted || cancelToken.isCancelled) return;

          final statusCode = response.statusCode ?? 0;
          if (statusCode == 200 || statusCode == 206) {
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
      });

      staggerTimers.add(timer);
    }

    return completer.future.timeout(
      Duration(milliseconds: overallTimeoutMs),
      onTimeout: () {
        for (final t in staggerTimers) {
          t.cancel();
        }
        for (final c in cancelTokens) {
          if (!c.isCancelled) c.cancel('line_race_timeout');
        }

        final first = racingTargets.first;
        final clean = HikerActionParser.extractUrlAndHeaders(first.url, initialHeaders: first.headers);
        return MultiLineRaceWinner(
          playUrl: clean.url,
          lineName: first.label,
          headers: clean.headers,
          candidateTracks: allTracks,
          isMultiLine: true,
        );
      },
    );
  }
}
