import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../dsl/dsl_episode_play_resolver.dart';
import '../network/http_client.dart';
import '../router/hiker_action_parser.dart';
import 'hiker_media_action.dart';
import 'line_health_memory.dart';
import 'm3u8_quality_service.dart';
import 'racing_quality_policy.dart';

/// 多线路并发赛跑胜出者模型
class MultiLineRaceWinner {
  final String playUrl;
  final String lineName;
  final Map<String, String> headers;
  final String? audioUrl;
  final List<M3u8Track> candidateTracks;
  final bool isMultiLine;
  final Set<String> failedUrls;

  const MultiLineRaceWinner({
    required this.playUrl,
    required this.lineName,
    this.headers = const {},
    this.audioUrl,
    this.candidateTracks = const [],
    this.isMultiLine = false,
    this.failedUrls = const {},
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
    return lower.contains('auth_key=') || lower.contains('token=') ||
        lower.contains('sign=') || lower.contains('upsig=') ||
        lower.contains('deadline=') || lower.contains('wssecret=') ||
        lower.contains('expires=') || lower.contains('key=');
  }

  static bool isDirectNonHttpStreamScheme(String url) {
    final lower = url.trim().toLowerCase();
    return lower.startsWith('file://') ||
        lower.startsWith('/') ||
        RegExp(r'^[a-z]:[\\/]', caseSensitive: false).hasMatch(lower) ||
        lower.startsWith('rtmp://') ||
        lower.startsWith('rtmps://') ||
        lower.startsWith('rtsp://') ||
        lower.startsWith('magnet:') ||
        lower.startsWith('thunder://') ||
        lower.startsWith('ed2k://');
  }

  /// 多线路并发求值与画质感知秒播赛跑 (支持包含 @lazyRule 的海阔视界多线路融合载荷)
  Future<MultiLineRaceWinner> raceMultiLinePlayback({
    required String rawPlayUrl,
    String? ruleTitle,
    String? detailUrl,
    int? position,
    Map<String, dynamic>? pageParams,
    String? preferredQuality,
    int maxConcurrentLines = 3,
    int staggerIntervalMs = 250,
    int hedgedDelayMs = 1200,
    int overallTimeoutMs = 2800,
    int qualityGraceWindowMs = 60,
    Future<void>? cancelled,
  }) async {
    final raceStopwatch = Stopwatch()..start();
    int scoreWithPref(String label, String url, int idx) {
      var score = RacingQualityPolicy.scoreCandidateQuality(label: label, url: url, rankIndex: idx) +
          LineHealthMemory.instance.scoreBonus(ruleTitle: ruleTitle, lineLabel: label, url: url);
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
        playUrl: single.url, lineName: single.label, headers: single.headers, audioUrl: single.audioUrl,
        candidateTracks: [M3u8Track(label: single.label, url: single.url, bandwidth: 0, isDefault: true, headers: single.headers, audioUrl: single.audioUrl)],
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
    final hasSeparateAudio = racingTargets.any((e) => e.audioUrl != null && e.audioUrl!.isNotEmpty);
    if (entries.every((e) => !needsHikerVideoResolution(e.url, pageParams: pageParams)) &&
        (hasSeparateAudio || racingTargets.any((e) => hasSensitiveAuthToken(e.url)))) {
      final winner = racingTargets.first;
      final clean = HikerActionParser.extractUrlAndHeaders(winner.url, initialHeaders: winner.headers);
      return MultiLineRaceWinner(
        playUrl: clean.url, lineName: winner.label, headers: clean.headers, audioUrl: winner.audioUrl,
        candidateTracks: scoredIndices.map((idx) {
          final e = entries[idx];
          return M3u8Track(label: e.label, url: e.url, bandwidth: 0, isDefault: idx == scoredIndices.first, headers: e.headers, audioUrl: e.audioUrl);
        }).toList(),
        isMultiLine: true,
      );
    }
    final completer = Completer<MultiLineRaceWinner>();
    final raceCancelled = Completer<void>();
    final List<CancelToken> cancelTokens = [];
    final List<Timer> staggerTimers = [];
    final allTracks = scoredIndices.map((idx) {
      final e = entries[idx];
      return M3u8Track(label: e.label, url: e.url, bandwidth: 0, isDefault: false, headers: e.headers, audioUrl: e.audioUrl);
    }).toList();

    late final RaceQualityArbiter<({int index, HikerPlaybackEntry entry, String url, Map<String, String> headers})> arbiter;
    final resolvedSnapshots = <int, ({String label, String url, Map<String, String> headers})>{};
    final failedEntryIndices = <int>{};
    final failedRawUrls = <String>{};

    void cleanupPending() {
      if (!raceCancelled.isCompleted) raceCancelled.complete();
      for (final t in staggerTimers) {
        t.cancel();
      }
      for (final c in cancelTokens) {
        if (!c.isCancelled) c.cancel('line_race_winner_found');
      }
      arbiter.dispose();
    }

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
          failedUrls: Set<String>.unmodifiable(failedRawUrls),
        );
      }
      final first = racingTargets.first;
      final clean = HikerActionParser.extractUrlAndHeaders(first.url, initialHeaders: first.headers);
      return MultiLineRaceWinner(
        playUrl: clean.url, lineName: first.label, headers: clean.headers, audioUrl: first.audioUrl,
        candidateTracks: allTracks, isMultiLine: true,
      );
    }

    arbiter = RaceQualityArbiter(
      graceWindowMs: qualityGraceWindowMs,
      onWinner: (picked) {
        if (completer.isCompleted) return;
        LineHealthMemory.instance.recordSuccess(ruleTitle: ruleTitle, lineLabel: picked.entry.label, url: picked.url, latencyMs: raceStopwatch.elapsedMilliseconds);
        final tracks = <M3u8Track>[];
        for (final entry in allTracks.asMap().entries) {
          final t = entry.value;
          final isWin = entry.key == picked.index;
          if (isWin) {
            tracks.add(M3u8Track(
              label: M3u8QualityService.resolveDisplayBadgeLabel(trackLabel: t.label, trackUrl: picked.url),
              url: picked.url, bandwidth: t.bandwidth, isDefault: true,
              headers: picked.headers, audioUrl: picked.entry.audioUrl ?? t.audioUrl,
            ));
            continue;
          }
          if (failedEntryIndices.contains(entry.key)) continue;
          final snap = resolvedSnapshots[entry.key];
          if (snap != null) {
            tracks.add(M3u8Track(
              label: M3u8QualityService.resolveDisplayBadgeLabel(trackLabel: snap.label, trackUrl: snap.url),
              url: snap.url, bandwidth: t.bandwidth, isDefault: false,
              headers: snap.headers, audioUrl: t.audioUrl,
            ));
          } else {
            tracks.add(t);
          }
        }
        tracks.sort((a, b) => RacingQualityPolicy.scoreCandidateQuality(
              label: b.label, url: b.url, bandwidth: b.bandwidth,
            ).compareTo(RacingQualityPolicy.scoreCandidateQuality(
              label: a.label, url: a.url, bandwidth: a.bandwidth,
            )));
        completer.complete(MultiLineRaceWinner(
          playUrl: picked.url, lineName: picked.entry.label, headers: picked.headers,
          audioUrl: picked.entry.audioUrl, candidateTracks: tracks, isMultiLine: true,
          failedUrls: Set<String>.unmodifiable(failedRawUrls),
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
        unresolved: needsHikerVideoResolution(entry.url, pageParams: pageParams),
      ));
    }
    arbiter.sealCandidates();

    HikerRule? preloadedRule;
    if (debugResolveOverride == null && ruleTitle != null && ruleTitle.isNotEmpty) {
      preloadedRule = AppDatabase.getCachedRuleByTitle(ruleTitle);
      if (preloadedRule == null) {
        try {
          preloadedRule = await AppDatabase.instance.getRuleByTitle(ruleTitle);
        } catch (_) {}
      }
    }

    var backupsTriggered = false;
    final backupStarters = <void Function()>[];
    void triggerHedgedBackupsNow() {
      if (backupsTriggered || completer.isCompleted || raceCancelled.isCompleted) return;
      backupsTriggered = true;
      for (final t in staggerTimers) { t.cancel(); }
      staggerTimers.clear();
      for (final start in backupStarters) { start(); }
    }

    for (int i = 0; i < racingTargets.length; i++) {
      final entry = racingTargets[i];
      final slotIdx = candidateIndices[i];
      final cancelToken = CancelToken();
      cancelTokens.add(cancelToken);
      var started = false;

      Future<void> runLineProbe() async {
        if (started || completer.isCompleted || cancelToken.isCancelled || raceCancelled.isCompleted) return;
        started = true;
        void markLineFailed() {
          failedEntryIndices.add(i);
          failedRawUrls.add(entry.rawUrl ?? entry.url);
          LineHealthMemory.instance.recordFailure(ruleTitle: ruleTitle, lineLabel: entry.label, url: entry.url);
          arbiter.markFailed(slotIdx);
          if (i == 0) triggerHedgedBackupsNow();
        }

        try {
          String candidateUrl = entry.url.trim();
          Map<String, String> candidateHeaders = Map<String, String>.from(entry.headers);

          for (int depth = 0; depth < 2; depth++) {
            if (debugResolveOverride == null &&
                DslEpisodePlayResolver.needsDslResolution(candidateUrl, pageParams: pageParams)) {
              final dslResolved = await DslEpisodePlayResolver.resolveSingleUrl(
                candidateUrl, pageParams: pageParams, initialHeaders: candidateHeaders, cancelled: raceCancelled.future,
              );
              if (dslResolved == null || completer.isCompleted || cancelToken.isCancelled || raceCancelled.isCompleted) {
                if (!cancelToken.isCancelled && !raceCancelled.isCompleted) markLineFailed();
                return;
              }
              candidateUrl = dslResolved.url;
              candidateHeaders.addAll(dslResolved.headers);
              if (!needsHikerVideoResolution(candidateUrl, pageParams: pageParams)) break;
              continue;
            }
            final resolved = debugResolveOverride != null
                ? await debugResolveOverride!(candidateUrl)
                : await resolveHikerMediaAction(
                    candidateUrl, ruleTitle: ruleTitle, rule: preloadedRule,
                    detailUrl: detailUrl, position: position, pageParams: pageParams,
                    cancelled: raceCancelled.future,
                  );
            if (resolved == null || completer.isCompleted || cancelToken.isCancelled || raceCancelled.isCompleted) {
              if (!cancelToken.isCancelled && !raceCancelled.isCompleted) markLineFailed();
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
          if (finalUrl.isEmpty || isInvalidResolvedMediaUrl(finalUrl)) {
            markLineFailed();
            return;
          }
          if (!finalUrl.startsWith('http://') && !finalUrl.startsWith('https://') && !isDirectNonHttpStreamScheme(finalUrl)) {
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

          if (isDirectNonHttpStreamScheme(finalUrl) || hasSensitiveAuthToken(finalUrl)) {
            arbiter.markSuccess(slotIdx);
            return;
          }

          final probeRes = debugHttpProbeOverride != null
              ? await debugHttpProbeOverride!(finalUrl, extracted.headers, cancelToken)
              : await RacingQualityPolicy.probeHttpStream(_dio, finalUrl, extracted.headers, cancelToken);

          if (completer.isCompleted || cancelToken.isCancelled) return;

          if (RacingQualityPolicy.isValidMediaProbeResponse(
            probeRes.statusCode,
            probeRes.data,
            contentType: probeRes.contentType,
          )) {
            if (probeRes.data != null && probeRes.data!.isNotEmpty) {
              final text = String.fromCharCodes(probeRes.data!);
              if (text.contains('#EXT-X-STREAM-INF:')) {
                final subs = M3u8QualityService.instance.parseMasterPlaylist(text, finalUrl);
                if (subs.isNotEmpty) {
                  final pickedSub = PlayerQualityMemory.pickBestOrPreferredTrack(subs, preferredQuality: preferredQuality);
                  final subScore = scoreWithPref(pickedSub.label, pickedSub.url, i);
                  resolvedSnapshots[i] = (label: pickedSub.label, url: pickedSub.url, headers: extracted.headers);
                  arbiter.updateCandidate(
                    slotIdx,
                    (index: i, entry: entry, url: pickedSub.url, headers: extracted.headers),
                    subScore,
                    unresolved: false,
                  );
                }
              }
            }
            arbiter.markSuccess(slotIdx);
          } else {
            markLineFailed();
          }
        } catch (_) {
          if (!cancelToken.isCancelled) markLineFailed();
        }
      }

      if (i == 0 || (staggerIntervalMs <= 0 && hedgedDelayMs <= 0)) {
        unawaited(runLineProbe());
      } else {
        backupStarters.add(() => unawaited(runLineProbe()));
        final delayMs = (hedgedDelayMs > 0 ? hedgedDelayMs : 0) + (i - 1) * (staggerIntervalMs > 0 ? staggerIntervalMs : 0);
        staggerTimers.add(Timer(Duration(milliseconds: delayMs), () { backupsTriggered = true; unawaited(runLineProbe()); }));
      }
    }

    if (cancelled != null) unawaited(cancelled.whenComplete(() { cleanupPending(); if (!completer.isCompleted) completer.complete(buildFallbackFromSnapshots()); }));

    return completer.future.timeout(Duration(milliseconds: overallTimeoutMs), onTimeout: () { cleanupPending(); return buildFallbackFromSnapshots(); });
  }

  /// 轻量探测单条候选流是否真实可达且非伪 200 HTML 错误页
  Future<bool> probePlayableStream(
    String finalUrl,
    Map<String, String> headers, {
    CancelToken? cancelToken,
  }) async {
    final clean = HikerActionParser.extractUrlAndHeaders(finalUrl).url.trim();
    if (clean.isEmpty || isInvalidResolvedMediaUrl(clean)) return false;
    if (!clean.startsWith('http://') && !clean.startsWith('https://')) {
      return isDirectNonHttpStreamScheme(clean);
    }
    if (hasSensitiveAuthToken(clean)) {
      return true;
    }
    try {
      final token = cancelToken ?? CancelToken();
      final res = debugHttpProbeOverride != null
          ? await debugHttpProbeOverride!(clean, headers, token)
          : await RacingQualityPolicy.probeHttpStream(_dio, clean, headers, token);
      return RacingQualityPolicy.isValidMediaProbeResponse(
        res.statusCode,
        res.data,
        contentType: res.contentType,
      );
    } catch (_) {
      return false;
    }
  }
}
