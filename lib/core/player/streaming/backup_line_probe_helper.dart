import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../line_health_memory.dart';
import '../m3u8_quality_service.dart';
import '../multi_line_racing_engine.dart';
import '../../router/hiker_action_parser.dart';

typedef BackupLineProbeFn = Future<bool> Function(String url, Map<String, String> headers);

/// 协议无关的播放期备线去重、并发轻探活与健康分择优调度器
class BackupLineProbeHelper {
  BackupLineProbeHelper._();

  static const int maxConcurrentBackupProbes = 3;
  static const Duration backupProbeTimeout = Duration(milliseconds: 1500);

  /// 归一化本地代理包壳地址（剥离 `/proxy?url=...`），避免同源备线重复命中
  static String normalizeComparableUrl(String raw) {
    final clean = HikerActionParser.extractUrlAndHeaders(raw).url.trim();
    final uri = Uri.tryParse(clean);
    if (uri != null &&
        (uri.host == '127.0.0.1' || uri.host == 'localhost') &&
        uri.path == '/proxy') {
      final inner = uri.queryParameters['url']?.trim();
      if (inner != null && inner.isNotEmpty) return inner;
    }
    return clean;
  }

  /// 并发轻探活候选备线（按 [LineHealthMemory] 历史评分降序择优 Top-N）
  static Future<String?> pickFastestHealthyBackup(
    List<({String url, String label})> candidates, {
    String? ruleTitle,
    BackupLineProbeFn? probe,
  }) async {
    if (candidates.isEmpty) return null;
    final scored = List<({String url, String label})>.from(candidates)
      ..sort(
        (a, b) => LineHealthMemory.instance
            .scoreBonus(ruleTitle: ruleTitle, lineLabel: b.label, url: b.url)
            .compareTo(LineHealthMemory.instance.scoreBonus(ruleTitle: ruleTitle, lineLabel: a.label, url: a.url)),
      );

    final top = scored.take(maxConcurrentBackupProbes).toList(growable: false);
    final fn = probe ?? ((u, h) => MultiLineRacingEngine.instance.probePlayableStream(u, h));
    final winner = Completer<String?>();
    var remaining = top.length;

    for (final c in top) {
      final parsed = HikerActionParser.extractUrlAndHeaders(c.url);
      final sw = Stopwatch()..start();
      unawaited(
        Future<bool>.sync(() => fn(parsed.url, parsed.headers))
            .timeout(backupProbeTimeout, onTimeout: () => false)
            .catchError((_) => false)
            .then((ok) {
          sw.stop();
          if (ok) {
            LineHealthMemory.instance.recordSuccess(
              ruleTitle: ruleTitle,
              lineLabel: c.label,
              url: c.url,
              latencyMs: sw.elapsedMilliseconds,
            );
            if (!winner.isCompleted) winner.complete(c.url);
          } else {
            LineHealthMemory.instance.recordFailure(
              ruleTitle: ruleTitle,
              lineLabel: c.label,
              url: c.url,
            );
            remaining--;
            if (remaining <= 0 && !winner.isCompleted) {
              winner.complete(null);
            }
          }
        }),
      );
    }

    return winner.future;
  }

  /// 故障切轨或并发探测切换至备用数据源，保持当前可信播放位置对齐
  static Future<bool> tryFailoverToBackup({
    required Completer<void>? episodeRequest,
    required M3u8Track? currentTrack,
    required List<M3u8Track> m3u8Tracks,
    required Set<String> failedTrackUrls,
    required List<dynamic>? episodes,
    required int currentEpIndex,
    required int currentBackupIndex,
    required String? resolvedPlayUrl,
    required Duration position,
    required Duration? pendingResumePosition,
    required bool Function(Completer<void> req) isCurrentEpisode,
    required Future<bool> Function(M3u8Track track, Completer<void> request) openAlternateTrack,
    required Future<bool> Function(String url, {Duration? inheritPosition}) initPlayer,
    required void Function(int newBackupIndex) onBackupIndexChanged,
    required void Function(String text, IconData? icon) showOsd,
    String? ruleTitle,
    BackupLineProbeFn? probeBackup,
  }) async {
    final request = episodeRequest;
    if (request == null || !isCurrentEpisode(request)) return false;
    if (currentTrack != null) {
      failedTrackUrls.add(currentTrack.url);
      LineHealthMemory.instance.recordFailure(ruleTitle: ruleTitle, lineLabel: currentTrack.label, url: currentTrack.url);
    } else if (resolvedPlayUrl != null && resolvedPlayUrl.isNotEmpty) {
      LineHealthMemory.instance.recordFailure(ruleTitle: ruleTitle, lineLabel: '主线', url: resolvedPlayUrl);
    }

    for (final track in List<M3u8Track>.of(m3u8Tracks)) {
      if (failedTrackUrls.contains(track.url)) continue;
      if (await openAlternateTrack(track, request)) return true;
      if (!isCurrentEpisode(request)) return false;
      failedTrackUrls.add(track.url);
    }

    if (episodes == null || currentEpIndex < 0 || currentEpIndex >= episodes.length) {
      return false;
    }

    final normalizedFailed = failedTrackUrls.map(normalizeComparableUrl).toSet();
    final normalizedResolved = resolvedPlayUrl != null ? normalizeComparableUrl(resolvedPlayUrl) : '';
    final ep = episodes[currentEpIndex];
    if (ep['backupSources'] != null) {
      try {
        final rawBackups = (jsonDecode(ep['backupSources']!) as List).whereType<Map>().toList();
        final seenNorms = <String>{...normalizedFailed, if (normalizedResolved.isNotEmpty) normalizedResolved};
        final backups = <({String url, String label})>[];
        for (final b in rawBackups) {
          final u = b['url']?.toString().trim() ?? '';
          if (u.isEmpty) continue;
          final norm = normalizeComparableUrl(u);
          if (failedTrackUrls.contains(u) || u == resolvedPlayUrl || !seenNorms.add(norm)) continue;
          final label = b['name']?.toString().trim() ?? b['label']?.toString().trim() ?? '备线';
          backups.add((url: u, label: label));
        }

        if (backups.isNotEmpty) {
          final nextUrl = await pickFastestHealthyBackup(backups, ruleTitle: ruleTitle, probe: probeBackup);
          if (nextUrl != null && nextUrl.isNotEmpty) {
            if (!isCurrentEpisode(request)) return false;
            failedTrackUrls.add(nextUrl);
            final currentPos = position > Duration.zero ? position : pendingResumePosition;
            final opened = await initPlayer(nextUrl, inheritPosition: currentPos);
            if (opened) {
              final index = rawBackups.indexWhere((b) => b['url']?.toString().trim() == nextUrl);
              onBackupIndexChanged(index + 1); // The drawer places the primary line at zero.
            }
            return opened;
          }
        }
      } catch (_) {}
    }
    return false;
  }
}
