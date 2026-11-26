import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../network/http_client.dart';
import '../router/hiker_action_parser.dart';
import 'hiker_media_action.dart';
import 'm3u8_quality_service.dart';
import 'racing_quality_policy.dart';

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

  Dio get _dio => AppHttpClient.instance.directDio;

  @visibleForTesting
  Future<String?> Function(String candidateUrl)? debugResolveOverride;

  @visibleForTesting
  Future<({int statusCode, List<int>? data, String? contentType})> Function(
    String finalUrl,
    Map<String, String> headers,
    CancelToken cancelToken,
  )? debugHttpProbeOverride;

  static bool hasSensitiveAuthToken(String url) {
    final lower = url.toLowerCase();
    return lower.contains('auth_key=') ||
        lower.contains('token=') ||
        lower.contains('sign=') ||
        lower.contains('wssecret=') ||
        lower.contains('expires=') ||
        lower.contains('key=');
  }

  /// 多线路并发求值与画质感知秒播赛跑 (支持包含 @lazyRule 的海阔视界多线路融合载荷)
  Future<MultiLineRaceWinner> raceMultiLinePlayback({
    required String rawPlayUrl,
    String? ruleTitle,
    String? detailUrl,
    int? position,
    String? preferredQuality,
    int maxConcurrentLines = 8,
    int staggerIntervalMs = 0,
    int overallTimeoutMs = 5500,
    int qualityGraceWindowMs = 650,
  }) async {
    int scoreWithPref(String label, String url, int idx) {
      var score = RacingQualityPolicy.scoreCandidateQuality(label: label, url: url, rankIndex: idx);
      if (preferredQuality != null && preferredQuality.isNotEmpty) {
        final q = M3u8QualityService.inferQualityFromHint(label: label, url: url);
        if (q != null && q.toUpperCase() == preferredQuality.toUpperCase()) {
          score += 700;
        }
      }
      return score;
    }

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

    // 存在多条可用线路：先按画质优先级降序挑选前 N 条高画质线路并发竞速，哪个快播放哪个
    final scoredIndices = List<int>.generate(entries.length, (i) => i)
      ..sort((a, b) {
        final sb = scoreWithPref(entries[b].label, entries[b].url, b);
        final sa = scoreWithPref(entries[a].label, entries[a].url, a);
        return sb != sa ? sb.compareTo(sa) : a.compareTo(b);
      });
    final racingTargets = scoredIndices.take(maxConcurrentLines).map((i) => entries[i]).toList();
    final completer = Completer<MultiLineRaceWinner>();
    final List<CancelToken> cancelTokens = [];
    final List<Timer> staggerTimers = [];
    final allTracks = scoredIndices.map((idx) {
      final e = entries[idx];
      return M3u8Track(
        label: e.label,
        url: e.url,
        bandwidth: 0,
        isDefault: false,
        headers: e.headers,
      );
    }).toList();

    late final RaceQualityArbiter<({int index, HikerPlaybackEntry entry, String url, Map<String, String> headers})> arbiter;
    void cleanupPending() {
      for (final t in staggerTimers) {
        t.cancel();
      }
      for (final c in cancelTokens) {
        if (!c.isCancelled) c.cancel('line_race_winner_found');
      }
      arbiter.dispose();
    }

    final resolvedSnapshots = <int, ({String label, String url, Map<String, String> headers})>{};
    final failedEntryIndices = <int>{};

    MultiLineRaceWinner buildFallbackFromSnapshots() {
      if (resolvedSnapshots.isNotEmpty) {
        int bestIdx = resolvedSnapshots.keys.first;
        int bestScore = -1 << 30;
        for (final entry in resolvedSnapshots.entries) {
          final s = scoreWithPref(entry.value.label, entry.value.url, entry.key);
          if (s > bestScore) {
            bestScore = s;
            bestIdx = entry.key;
          }
        }
        final bestSnap = resolvedSnapshots[bestIdx]!;
        final tracks = <M3u8Track>[
          for (final e in allTracks.asMap().entries)
            if (!failedEntryIndices.contains(e.key))
              resolvedSnapshots[e.key] != null
                  ? M3u8Track(
                      label: M3u8QualityService.resolveDisplayBadgeLabel(
                        trackLabel: resolvedSnapshots[e.key]!.label,
                        trackUrl: resolvedSnapshots[e.key]!.url,
                      ),
                      url: resolvedSnapshots[e.key]!.url,
                      bandwidth: e.value.bandwidth,
                      isDefault: e.key == bestIdx,
                      headers: resolvedSnapshots[e.key]!.headers,
                    )
                  : e.value,
        ];
        return MultiLineRaceWinner(
          playUrl: bestSnap.url,
          lineName: bestSnap.label,
          headers: bestSnap.headers,
          candidateTracks: tracks,
          isMultiLine: true,
        );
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
    }

    arbiter = RaceQualityArbiter(
      graceWindowMs: qualityGraceWindowMs,
      onWinner: (picked) {
        if (completer.isCompleted) return;
        final tracks = <M3u8Track>[];
        for (final entry in allTracks.asMap().entries) {
          final t = entry.value;
          final isWin = entry.key == picked.index;
          if (isWin) {
            tracks.add(M3u8Track(
              label: M3u8QualityService.resolveDisplayBadgeLabel(trackLabel: t.label, trackUrl: picked.url),
              url: picked.url,
              bandwidth: t.bandwidth,
              isDefault: true,
              headers: picked.headers,
            ));
            continue;
          }
          if (failedEntryIndices.contains(entry.key)) continue;
          final snap = resolvedSnapshots[entry.key];
          if (snap != null) {
            tracks.add(M3u8Track(
              label: M3u8QualityService.resolveDisplayBadgeLabel(trackLabel: snap.label, trackUrl: snap.url),
              url: snap.url,
              bandwidth: t.bandwidth,
              isDefault: false,
              headers: snap.headers,
            ));
          } else {
            tracks.add(t);
          }
        }
        tracks.sort((a, b) => RacingQualityPolicy.scoreCandidateQuality(
              label: b.label,
              url: b.url,
              bandwidth: b.bandwidth,
            ).compareTo(RacingQualityPolicy.scoreCandidateQuality(
              label: a.label,
              url: a.url,
              bandwidth: a.bandwidth,
            )));
        completer.complete(MultiLineRaceWinner(
          playUrl: picked.url,
          lineName: picked.entry.label,
          headers: picked.headers,
          candidateTracks: tracks,
          isMultiLine: true,
        ));
        cleanupPending();
      },
      onAllFailed: () {
        if (completer.isCompleted) return;
        completer.complete(buildFallbackFromSnapshots());
        cleanupPending();
      },
    );

    final candidateIndices = <int>[];
    for (int i = 0; i < racingTargets.length; i++) {
      final entry = racingTargets[i];
      final score = scoreWithPref(entry.label, entry.url, i);
      candidateIndices.add(arbiter.addCandidate(
        (index: i, entry: entry, url: entry.url.trim(), headers: Map<String, String>.from(entry.headers)),
        score,
        unresolved: needsHikerVideoResolution(entry.url),
      ));
    }
    arbiter.sealCandidates();

    HikerRule? preloadedRule;
    if (debugResolveOverride == null && ruleTitle != null && ruleTitle.isNotEmpty) {
      try {
        preloadedRule = await AppDatabase.instance.getRuleByTitle(ruleTitle);
      } catch (_) {}
    }

    for (int i = 0; i < racingTargets.length; i++) {
      final entry = racingTargets[i];
      final slotIdx = candidateIndices[i];
      final cancelToken = CancelToken();
      cancelTokens.add(cancelToken);

      Future<void> runLineProbe() async {
        if (completer.isCompleted || cancelToken.isCancelled) return;
        void markLineFailed() {
          failedEntryIndices.add(i);
          arbiter.markFailed(slotIdx);
        }

        try {
          String candidateUrl = entry.url.trim();
          Map<String, String> candidateHeaders = Map<String, String>.from(entry.headers);

          for (int depth = 0; depth < 2; depth++) {
            final resolved = debugResolveOverride != null
                ? await debugResolveOverride!(candidateUrl)
                : await resolveHikerMediaAction(
                    candidateUrl,
                    ruleTitle: ruleTitle,
                    rule: preloadedRule,
                    detailUrl: detailUrl,
                    position: position,
                  );
            if (resolved == null || completer.isCompleted || cancelToken.isCancelled) {
              if (!cancelToken.isCancelled) markLineFailed();
              return;
            }
            final resolvedEntries = HikerActionParser.parsePlaybackPayload(resolved);
            if (resolvedEntries.isEmpty) {
              candidateUrl = resolved;
            } else {
              candidateUrl = resolvedEntries.first.url;
              candidateHeaders.addAll(resolvedEntries.first.headers);
            }
            if (HikerActionParser.parseScriptAction(candidateUrl) == null) break;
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
          if (finalUrl.isEmpty) {
            markLineFailed();
            return;
          }

          final resolvedScore = scoreWithPref(entry.label, finalUrl, i);
          resolvedSnapshots[i] = (label: entry.label, url: finalUrl, headers: extracted.headers);
          arbiter.updateCandidate(
            slotIdx,
            (index: i, entry: entry, url: finalUrl, headers: extracted.headers),
            resolvedScore,
            unresolved: false,
          );

          if ((!finalUrl.startsWith('http://') && !finalUrl.startsWith('https://')) ||
              hasSensitiveAuthToken(finalUrl)) {
            arbiter.markSuccess(slotIdx);
            return;
          }

          final probeRes = debugHttpProbeOverride != null
              ? await debugHttpProbeOverride!(finalUrl, extracted.headers, cancelToken)
              : await _probeHttpStream(finalUrl, extracted.headers, cancelToken);

          if (completer.isCompleted || cancelToken.isCancelled) return;

          if (RacingQualityPolicy.isValidMediaProbeResponse(
            probeRes.statusCode,
            probeRes.data,
            contentType: probeRes.contentType,
          )) {
            arbiter.markSuccess(slotIdx);
          } else {
            markLineFailed();
          }
        } catch (_) {
          if (!cancelToken.isCancelled) markLineFailed();
        }
      }

      if (staggerIntervalMs <= 0) {
        unawaited(runLineProbe());
      } else {
        staggerTimers.add(Timer(Duration(milliseconds: i * staggerIntervalMs), runLineProbe));
      }
    }

    return completer.future.timeout(
      Duration(milliseconds: overallTimeoutMs),
      onTimeout: () {
        cleanupPending();
        return buildFallbackFromSnapshots();
      },
    );
  }

  /// 轻量探测单条候选流是否真实可达且非伪 200 HTML 错误页
  Future<bool> probePlayableStream(
    String finalUrl,
    Map<String, String> headers, {
    CancelToken? cancelToken,
  }) async {
    final clean = HikerActionParser.extractUrlAndHeaders(finalUrl).url.trim();
    if (clean.isEmpty) return false;
    if ((!clean.startsWith('http://') && !clean.startsWith('https://')) || hasSensitiveAuthToken(clean)) {
      return true;
    }
    try {
      final token = cancelToken ?? CancelToken();
      final res = debugHttpProbeOverride != null
          ? await debugHttpProbeOverride!(clean, headers, token)
          : await _probeHttpStream(clean, headers, token);
      return RacingQualityPolicy.isValidMediaProbeResponse(
        res.statusCode,
        res.data,
        contentType: res.contentType,
      );
    } catch (_) {
      return false;
    }
  }

  Future<({int statusCode, List<int>? data, String? contentType})> _probeHttpStream(
    String finalUrl,
    Map<String, String> headers,
    CancelToken cancelToken,
  ) async {
    Future<({int statusCode, List<int>? data, String? contentType})> sendProbe({required bool withRange}) async {
      final response = await _dio.get<ResponseBody>(
        finalUrl,
        options: Options(
          headers: {
            ...headers,
            if (withRange) 'Range': 'bytes=0-1024',
          },
          responseType: ResponseType.stream,
          sendTimeout: const Duration(milliseconds: 2500),
          receiveTimeout: const Duration(milliseconds: 2500),
          validateStatus: (status) => status != null && status < 500,
        ),
        cancelToken: cancelToken,
      );
      final status = response.statusCode ?? 0;
      final ct = response.headers.value('content-type');
      final body = response.data;
      if (body == null) return (statusCode: status, data: null, contentType: ct);

      final preview = <int>[];
      final done = Completer<void>();
      final sub = body.stream.listen(
        (chunk) {
          if (preview.length < 512 && chunk.isNotEmpty) {
            preview.addAll(chunk.take(512 - preview.length));
          }
          if ((preview.length >= 256 || status >= 400) && !done.isCompleted) {
            done.complete();
          }
        },
        onError: (_) {
          if (!done.isCompleted) done.complete();
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: true,
      );
      await done.future.timeout(const Duration(milliseconds: 1500), onTimeout: () {});
      unawaited(sub.cancel().catchError((_) {}));
      return (statusCode: status, data: preview, contentType: ct);
    }

    var res = await sendProbe(withRange: true);
    if (res.statusCode == 416 && !cancelToken.isCancelled) {
      res = await sendProbe(withRange: false);
    }
    return res;
  }
}
