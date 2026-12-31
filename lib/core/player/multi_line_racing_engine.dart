import 'dart:async';
import 'dart:convert';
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

  static final RegExp _sensitiveAuthParamReg = RegExp(
    r'(?:^|[?&])(?:auth_key|token|sign|upsig|deadline|wssecret|expires|key)=',
    caseSensitive: false,
  );

  static bool hasSensitiveAuthToken(String url) => _sensitiveAuthParamReg.hasMatch(url);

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
    int maxConcurrentLines = 4,
    int staggerIntervalMs = 50,
    int hedgedDelayMs = 0,
    int overallTimeoutMs = 2800,
    int qualityGraceWindowMs = 280,
    Future<void>? cancelled,
  }) async {
    final raceStopwatch = Stopwatch()..start();
    if (debugResolveOverride == null && debugHttpProbeOverride == null) {
      unawaited(LineHealthMemory.instance.ensureLoaded());
    }
    int scoreWithPref(String label, String url, int idx, {int bandwidth = 0}) {
      var score = RacingQualityPolicy.scoreCandidateQuality(label: label, url: url, rankIndex: idx, bandwidth: bandwidth) +
          LineHealthMemory.instance.scoreBonus(ruleTitle: ruleTitle, lineLabel: label, url: url);
      if (preferredQuality != null && preferredQuality.isNotEmpty) {
        final q = M3u8QualityService.inferQualityFromHint(label: label, url: url, bandwidth: bandwidth);
        if (q != null && q.toUpperCase() == preferredQuality.toUpperCase()) score += 1500;
      }
      return score;
    }

    var entries = HikerActionParser.parsePlaybackPayload(rawPlayUrl);
    if (entries.isEmpty) {
      final clean = HikerActionParser.extractUrlAndHeaders(rawPlayUrl);
      return MultiLineRaceWinner(
        playUrl: clean.url, lineName: '默认线路', headers: clean.headers,
        candidateTracks: [M3u8Track(label: '默认线路', url: clean.url, bandwidth: 0, isDefault: true, headers: clean.headers)],
        isMultiLine: false,
      );
    }
    entries = RacingAuthFilter.filterPreferredAuthEntries(entries);
    if (entries.length > 1 && !needsHikerVideoResolution(entries.first.url, pageParams: pageParams) && RacingAuthFilter.isLoopbackProxyUrl(entries.first.url)) {
      final firstClean = HikerActionParser.extractUrlAndHeaders(entries.first.url, initialHeaders: entries.first.headers);
      return MultiLineRaceWinner(playUrl: firstClean.url, lineName: entries.first.label, headers: firstClean.headers, audioUrl: entries.first.audioUrl, candidateTracks: RacingAuthFilter.toCandidateTracks(entries), isMultiLine: true);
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
    final racingSlots = RacingQualityPolicy.selectStratifiedIndices(
      scoredIndices: List<int>.generate(scoredIndices.length, (i) => i),
      maxCount: maxConcurrentLines,
      baseScoreOf: (s) => scoreWithPref(entries[scoredIndices[s]].label, entries[scoredIndices[s]].url, scoredIndices[s]),
    );
    final racingTargets = racingSlots.map((s) => entries[scoredIndices[s]]).toList();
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
    final resolvedSnapshots = <int, ({String label, String url, Map<String, String> headers, String? audioUrl, int score, List<M3u8Track> subs})>{};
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

    List<M3u8Track> buildMergedSortedTracks(int pickedSlot, String pickedUrl, Map<String, String> pickedHeaders, HikerPlaybackEntry pickedEntry) {
      final seen = <String>{};
      final out = <M3u8Track>[];
      final scoreByUrl = <String, int>{};
      void pushTrack(M3u8Track t, int s) {
        final key = HikerActionParser.extractUrlAndHeaders(t.url).url.trim();
        if (key.isEmpty || !seen.add(key)) return;
        scoreByUrl[key] = s;
        out.add(t);
      }
      for (final entry in allTracks.asMap().entries) {
        final slot = entry.key;
        final t = entry.value;
        if (slot == pickedSlot) {
          final snap = resolvedSnapshots[slot];
          pushTrack(M3u8Track(label: M3u8QualityService.resolveDisplayBadgeLabel(trackLabel: snap?.label ?? t.label, trackUrl: pickedUrl), url: pickedUrl, bandwidth: t.bandwidth, isDefault: true, headers: pickedHeaders, audioUrl: pickedEntry.audioUrl ?? t.audioUrl), snap?.score ?? scoreWithPref(t.label, pickedUrl, slot));
          for (final sub in snap?.subs ?? const <M3u8Track>[]) {
            pushTrack(sub, scoreWithPref(sub.label, sub.url, slot, bandwidth: sub.bandwidth));
          }
          continue;
        }
        if (failedEntryIndices.contains(slot)) continue;
        final snap = resolvedSnapshots[slot];
        if (snap != null) {
          pushTrack(M3u8Track(label: M3u8QualityService.resolveDisplayBadgeLabel(trackLabel: snap.label, trackUrl: snap.url), url: snap.url, bandwidth: t.bandwidth, isDefault: false, headers: snap.headers, audioUrl: t.audioUrl), snap.score);
          for (final sub in snap.subs) {
            pushTrack(sub, scoreWithPref(sub.label, sub.url, slot, bandwidth: sub.bandwidth));
          }
        } else {
          pushTrack(t, scoreWithPref(t.label, t.url, slot, bandwidth: t.bandwidth));
        }
      }
      out.sort((a, b) {
        final ka = HikerActionParser.extractUrlAndHeaders(a.url).url.trim();
        final kb = HikerActionParser.extractUrlAndHeaders(b.url).url.trim();
        return (scoreByUrl[kb] ?? 0).compareTo(scoreByUrl[ka] ?? 0);
      });
      return out;
    }

    MultiLineRaceWinner buildFallbackFromSnapshots() {
      if (resolvedSnapshots.isNotEmpty) {
        int bestIdx = resolvedSnapshots.keys.first;
        int bestScore = -1 << 30;
        for (final entry in resolvedSnapshots.entries) {
          final s = entry.value.score;
          if (s > bestScore) { bestScore = s; bestIdx = entry.key; }
        }
        final bestSnap = resolvedSnapshots[bestIdx]!;
        return MultiLineRaceWinner(
          playUrl: bestSnap.url, lineName: bestSnap.label, headers: bestSnap.headers, audioUrl: bestSnap.audioUrl,
          candidateTracks: buildMergedSortedTracks(bestIdx, bestSnap.url, bestSnap.headers, racingTargets.firstWhere((e) => e.label == bestSnap.label, orElse: () => racingTargets.first)),
          isMultiLine: true, failedUrls: Set<String>.unmodifiable(failedRawUrls),
        );
      }
      final first = racingTargets.first;
      final clean = HikerActionParser.extractUrlAndHeaders(first.url, initialHeaders: first.headers);
      return MultiLineRaceWinner(playUrl: clean.url, lineName: first.label, headers: clean.headers, audioUrl: first.audioUrl, candidateTracks: allTracks, isMultiLine: true, failedUrls: Set<String>.unmodifiable(failedRawUrls));
    }

    arbiter = RaceQualityArbiter(
      graceWindowMs: qualityGraceWindowMs,
      requiredPreferredScore: (preferredQuality != null && preferredQuality.isNotEmpty) ? 1500 : 0,
      onWinner: (picked) {
        if (completer.isCompleted) return;
        LineHealthMemory.instance.recordSuccess(ruleTitle: ruleTitle, lineLabel: picked.entry.label, url: picked.url, latencyMs: raceStopwatch.elapsedMilliseconds);
        completer.complete(MultiLineRaceWinner(
          playUrl: picked.url, lineName: picked.entry.label, headers: picked.headers, audioUrl: picked.entry.audioUrl,
          candidateTracks: buildMergedSortedTracks(picked.index, picked.url, picked.headers, picked.entry),
          isMultiLine: true, failedUrls: Set<String>.unmodifiable(failedRawUrls),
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
      final targetSlot = racingSlots[i];
      final entry = racingTargets[i];
      final score = scoreWithPref(entry.label, entry.url, scoredIndices[targetSlot]);
      final rawU = entry.url.trim();
      final awaitProbe = needsHikerVideoResolution(rawU, pageParams: pageParams) ||
          (!isDirectNonHttpStreamScheme(rawU) && !hasSensitiveAuthToken(rawU));
      candidateIndices.add(arbiter.addCandidate(
        (index: targetSlot, entry: entry, url: rawU, headers: Map<String, String>.from(entry.headers)),
        score,
        unresolved: awaitProbe,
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
    var externalAborted = false;
    cancelled?.whenComplete(() {
      externalAborted = true;
      cleanupPending();
      if (!completer.isCompleted) completer.complete(buildFallbackFromSnapshots());
    });
    if (externalAborted || raceCancelled.isCompleted) {
      cleanupPending();
      return buildFallbackFromSnapshots();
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
      final targetSlot = racingSlots[i];
      final entry = racingTargets[i];
      final slotIdx = candidateIndices[i];
      final cancelToken = CancelToken();
      cancelTokens.add(cancelToken);
      var started = false;

      Future<void> runLineProbe() async {
        if (started || completer.isCompleted || cancelToken.isCancelled || raceCancelled.isCompleted) return;
        started = true;
        void markLineFailed() {
          failedEntryIndices.add(targetSlot);
          failedRawUrls.add(entry.rawUrl ?? entry.url);
          LineHealthMemory.instance.recordFailure(ruleTitle: ruleTitle, lineLabel: entry.label, url: entry.url);
          arbiter.markFailed(slotIdx);
          if (i == 0) triggerHedgedBackupsNow();
        }

        try {
          String candidateUrl = entry.url.trim();
          Map<String, String> candidateHeaders = Map<String, String>.from(entry.headers);

          var stepParams = pageParams;
          for (int depth = 0; depth < 2; depth++) {
            if (debugResolveOverride == null && !needsHikerVideoResolution(candidateUrl, pageParams: stepParams)) break;
            if (debugResolveOverride == null &&
                DslEpisodePlayResolver.needsDslResolution(candidateUrl, pageParams: stepParams)) {
              final dslResolved = await DslEpisodePlayResolver.resolveSingleUrl(
                candidateUrl, pageParams: stepParams, initialHeaders: candidateHeaders, cancelled: raceCancelled.future,
              );
              if (dslResolved == null || completer.isCompleted || cancelToken.isCancelled || raceCancelled.isCompleted) {
                if (!cancelToken.isCancelled && !raceCancelled.isCompleted) markLineFailed();
                return;
              }
              candidateUrl = dslResolved.url;
              candidateHeaders.addAll(dslResolved.headers);
              stepParams = stepParams == null ? const {'__dslAlreadyResolved': true} : {...stepParams, '__dslAlreadyResolved': true};
              if (!needsHikerVideoResolution(candidateUrl, pageParams: stepParams)) break;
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
            final u = Uri.tryParse(candidateUrl);
            final qUrl = u?.queryParameters['url'];
            candidateUrl = (qUrl != null && qUrl.isNotEmpty)
                ? qUrl
                : candidateUrl.replaceFirst(RegExp(r'^hiker://video(?:://|\?url=)?'), '');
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

          final resolvedScore = scoreWithPref(entry.label, finalUrl, scoredIndices[targetSlot]);
          resolvedSnapshots[targetSlot] = (label: entry.label, url: finalUrl, headers: extracted.headers, audioUrl: entry.audioUrl, score: resolvedScore, subs: const <M3u8Track>[]);
          arbiter.updateCandidate(
            slotIdx,
            (index: targetSlot, entry: entry, url: finalUrl, headers: extracted.headers),
            resolvedScore,
            unresolved: !(isDirectNonHttpStreamScheme(finalUrl) || hasSensitiveAuthToken(finalUrl) || RacingAuthFilter.isLoopbackProxyUrl(finalUrl)),
          );

          if (isDirectNonHttpStreamScheme(finalUrl) || hasSensitiveAuthToken(finalUrl) || RacingAuthFilter.isLoopbackProxyUrl(finalUrl)) {
            arbiter.markSuccess(slotIdx);
            return;
          }

          final probeRes = debugHttpProbeOverride != null
              ? await debugHttpProbeOverride!(finalUrl, extracted.headers, cancelToken)
              : await RacingQualityPolicy.probeHttpStream(_dio, finalUrl, extracted.headers, cancelToken);

          if (completer.isCompleted || cancelToken.isCancelled) return;

          if (RacingQualityPolicy.isValidMediaProbeResponse(probeRes.statusCode, probeRes.data, contentType: probeRes.contentType)) {
            var postProbeScore = resolvedScore +
                RacingQualityPolicy.evaluateProbeQualityBonus(url: finalUrl, data: probeRes.data, contentType: probeRes.contentType);
            var targetUrl = finalUrl;
            var targetLabel = entry.label;
            var discoveredSubs = const <M3u8Track>[];
            if (probeRes.data != null && probeRes.data!.isNotEmpty) {
              try {
                final text = utf8.decode(probeRes.data!, allowMalformed: true);
                if (text.contains('#EXT-X-STREAM-INF:')) {
                  final completeLines = text.endsWith('\n') ? text : text.substring(0, text.lastIndexOf('\n') + 1);
                  final subs = completeLines.isNotEmpty
                      ? M3u8QualityService.instance.parseMasterPlaylist(completeLines, finalUrl, headers: extracted.headers)
                      : const <M3u8Track>[];
                  if (subs.isNotEmpty) {
                    discoveredSubs = subs;
                    final pickedSub = PlayerQualityMemory.pickBestOrPreferredTrack(subs, preferredQuality: preferredQuality);
                    postProbeScore = scoreWithPref(pickedSub.label, pickedSub.url, scoredIndices[targetSlot], bandwidth: pickedSub.bandwidth);
                    targetUrl = pickedSub.url;
                    targetLabel = pickedSub.label;
                  }
                }
              } catch (_) {}
            }
            resolvedSnapshots[targetSlot] = (label: targetLabel, url: targetUrl, headers: extracted.headers, audioUrl: entry.audioUrl, score: postProbeScore, subs: discoveredSubs);
            arbiter.updateCandidate(slotIdx, (index: targetSlot, entry: entry, url: targetUrl, headers: extracted.headers), postProbeScore, unresolved: false);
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
        final delayMs = (hedgedDelayMs > 0 ? hedgedDelayMs : 0) +
            (i - (hedgedDelayMs > 0 ? 1 : 0)) * (staggerIntervalMs > 0 ? staggerIntervalMs : 0);
        staggerTimers.add(Timer(Duration(milliseconds: delayMs), () { backupsTriggered = true; unawaited(runLineProbe()); }));
      }
    }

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
