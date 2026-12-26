import 'dart:async';
import '../network/http_client.dart';
import '../router/hiker_action_parser.dart';
import 'm3u8_quality_service.dart';
import 'multi_line_racing_engine.dart';
import 'racing_quality_policy.dart';

/// 多线程多线路与 M3U8 Master 混合场景下的画质发现、合并与记录增强器
///
/// 职责边界：
/// 1. 在多线融合模式开启时依然保留并展开 M3U8 Master 中的全部清晰度（4K/1080P/720P/360P），
///    彻底解决「明明有多画质却只能选一个」的问题；
/// 2. 并发探测其余备选线路的实际分辨率与子画质轨道，去重排序后动态记录回轨道列表；
/// 3. 将底层解码得到的物理像素尺寸回写到当前激活轨道与列表项上。
class PlayerTrackQualityEnricher {
  const PlayerTrackQualityEnricher._();

  static String _normUrl(String url) => HikerActionParser.extractUrlAndHeaders(url).url.trim();

  static int scoreTrack(M3u8Track t, int index) => RacingQualityPolicy.scoreCandidateQuality(
        label: t.label,
        url: t.url,
        rankIndex: index,
        bandwidth: t.bandwidth,
      );

  static bool isSameTrackUrl(M3u8Track? a, M3u8Track? b) {
    if (a == null || b == null) return false;
    final ua = _normUrl(a.url);
    final ub = _normUrl(b.url);
    return ua.isNotEmpty && ua == ub;
  }

  /// 过滤掉已被子清晰度展开的冗余 Master 入口，避免菜单出现重复画质标签
  static List<M3u8Track> filterVisibleMenuTracks(
    List<M3u8Track> tracks, {
    Set<String> masterUrls = const {},
  }) {
    if (tracks.length <= 1 || masterUrls.isEmpty) return tracks;
    final normMasters = masterUrls.map(_normUrl).where((e) => e.isNotEmpty).toSet();
    final filtered = tracks.where((t) => !normMasters.contains(_normUrl(t.url))).toList();
    return filtered.isNotEmpty ? filtered : tracks;
  }

  /// 判断候选列表是否包含至少 2 个不同的有效画质档位（用于区分“选画质”与“换线路”）
  static bool hasMultipleQualityTiers(List<M3u8Track> tracks) {
    final tiers = <String>{};
    for (final t in tracks) {
      final q = M3u8QualityService.inferQualityFromHint(
        label: t.label,
        url: t.url,
        bandwidth: t.bandwidth,
        resolution: t.resolution,
      );
      if (q != null) tiers.add(q.toUpperCase());
      if (tiers.length >= 2) return true;
    }
    return false;
  }

  /// 为清晰度二级菜单生成展示标签：尽量仅展示画质（4K/1080P/720P/360P）；仅当多个通道同为同一画质时才附加精简区分标识
  static List<String> formatMenuLabels(List<M3u8Track> tracks) {
    final baseQualities = tracks
        .map((t) => M3u8QualityService.inferQualityFromHint(
              label: t.label,
              url: t.url,
              bandwidth: t.bandwidth,
              resolution: t.resolution,
            ))
        .toList();
    final counts = <String, int>{};
    for (final q in baseQualities) {
      if (q != null) counts[q] = (counts[q] ?? 0) + 1;
    }
    return List<String>.generate(tracks.length, (i) {
      final t = tracks[i];
      final q = baseQualities[i];
      final cleanName = M3u8QualityService.sanitizeRouteLabel(t.label);
      if (q != null) {
        if ((counts[q] ?? 0) <= 1) return q;
        if (cleanName.isNotEmpty &&
            !M3u8QualityService.isGenericRouteLabel(cleanName) &&
            cleanName.toUpperCase() != q.toUpperCase()) {
          if (cleanName.toUpperCase().contains(q.toUpperCase())) return cleanName;
          return '$q · $cleanName';
        }
        return '$q · 源${i + 1}';
      }
      return (cleanName.isNotEmpty && !M3u8QualityService.isGenericRouteLabel(cleanName))
          ? cleanName
          : '自动画质';
    });
  }

  /// 将 Master M3U8 解析出的多清晰度子轨合并进多线路列表，保留其余可选线路并按画质降序排序
  static ({List<M3u8Track> tracks, M3u8Track active, M3u8Track preferred}) mergeAnalyzedMasterTracks({
    required List<M3u8Track> existingTracks,
    required M3u8Track? sourceTrack,
    required List<M3u8Track> analyzedSubTracks,
    Map<String, String> fallbackHeaders = const {},
    String? preferredQuality,
  }) {
    if (analyzedSubTracks.isEmpty) {
      final fallback = sourceTrack ??
          (existingTracks.isNotEmpty
              ? existingTracks.first
              : const M3u8Track(label: '自动画质', url: '', bandwidth: 0, isDefault: true));
      return (tracks: existingTracks, active: fallback, preferred: fallback);
    }

    final srcUrl = sourceTrack != null ? _normUrl(sourceTrack.url) : '';
    final multiOtherLines = existingTracks.where((t) => _normUrl(t.url) != srcUrl).toList();
    final expandedSubs = analyzedSubTracks.map((t) {
      final cleanLabel = M3u8QualityService.resolveDisplayBadgeLabel(
        trackLabel: t.label,
        trackUrl: t.url,
        trackResolution: t.resolution,
        trackBandwidth: t.bandwidth,
      );
      return M3u8Track(
        label: cleanLabel,
        url: t.url,
        bandwidth: t.bandwidth,
        resolution: t.resolution,
        isDefault: t.isDefault,
        headers: t.headers.isNotEmpty ? t.headers : fallbackHeaders,
      );
    }).toList();

    final seenUrls = <String>{};
    final merged = <M3u8Track>[];

    void appendUnique(M3u8Track track) {
      final key = _normUrl(track.url);
      if (key.isEmpty || !seenUrls.add(key)) return;
      merged.add(track);
    }

    if (sourceTrack != null) appendUnique(sourceTrack);
    for (final sub in expandedSubs) {
      appendUnique(sub);
    }
    for (final other in multiOtherLines) {
      appendUnique(other);
    }

    merged.sort((a, b) => scoreTrack(b, 0).compareTo(scoreTrack(a, 0)));
    final selected = PlayerQualityMemory.pickBestOrPreferredTrack(
      expandedSubs,
      preferredQuality: preferredQuality,
    );
    return (tracks: merged, active: sourceTrack ?? selected, preferred: selected);
  }

  /// 将异步探测发现的新清晰度合并回当前轨道池，同时自动剔除已确认失效的源
  static List<M3u8Track> mergeDiscoveredTracks({
    required List<M3u8Track> currentTracks,
    required M3u8Track? activeTrack,
    required Map<String, List<M3u8Track>> replacementsByRawUrl,
    Set<String> failedRawUrls = const {},
  }) {
    if (replacementsByRawUrl.isEmpty && failedRawUrls.isEmpty) return currentTracks;
    final activeKey = activeTrack != null ? _normUrl(activeTrack.url) : '';
    final normalizedFails = failedRawUrls.map(_normUrl).toSet();
    final seenUrls = <String>{};
    final merged = <M3u8Track>[];

    void addTrack(M3u8Track t) {
      final k = _normUrl(t.url);
      if (k.isEmpty || !seenUrls.add(k)) return;
      merged.add(t);
    }

    for (final t in currentTracks) {
      final key = _normUrl(t.url);
      if (key == activeKey && activeKey.isNotEmpty) {
        addTrack(t);
        continue;
      }
      if (failedRawUrls.contains(t.url) || (key.isNotEmpty && normalizedFails.contains(key))) {
        continue;
      }
      final rep = replacementsByRawUrl[t.url] ?? replacementsByRawUrl[key];
      if (rep != null && rep.isNotEmpty) {
        for (final r in rep) {
          addTrack(r);
        }
      } else {
        addTrack(t);
      }
    }

    merged.sort((a, b) => scoreTrack(b, 0).compareTo(scoreTrack(a, 0)));
    return merged;
  }

  /// 手动切换轨道或故障/自愈重连后，保留先前已记录的全部可用画质并更新目标轨道状态
  static ({List<M3u8Track> tracks, M3u8Track? currentTrack}) mergePreservedTracksAfterSwitch({
    required List<M3u8Track> preservedTracks,
    required M3u8Track? switchedFrom,
    required List<M3u8Track> resolvedBatch,
    Set<String> failedTrackUrls = const {},
  }) {
    final normalizedFails = failedTrackUrls.map(_normUrl).toSet();
    final fromKey = switchedFrom != null ? _normUrl(switchedFrom.url) : '';
    final seenUrls = <String>{};
    final merged = <M3u8Track>[];

    void appendTrack(M3u8Track t) {
      final k = _normUrl(t.url);
      if (k.isEmpty || !seenUrls.add(k)) return;
      merged.add(t);
    }

    final normalizedResolved = resolvedBatch.map((item) {
      final cleanItem = M3u8QualityService.sanitizeRouteLabel(item.label);
      final keptLabel = (switchedFrom != null &&
              M3u8QualityService.isGenericRouteLabel(item.label) &&
              !M3u8QualityService.isGenericRouteLabel(switchedFrom.label))
          ? M3u8QualityService.sanitizeRouteLabel(switchedFrom.label)
          : (cleanItem.isNotEmpty && !M3u8QualityService.isGenericRouteLabel(cleanItem))
              ? cleanItem
              : M3u8QualityService.resolveDisplayBadgeLabel(
                  trackLabel: item.label,
                  trackUrl: item.url,
                  trackResolution: item.resolution,
                  trackBandwidth: item.bandwidth,
                );
      return M3u8Track(
        label: keptLabel,
        url: item.url,
        bandwidth: item.bandwidth,
        resolution: item.resolution,
        isDefault: item.isDefault,
        headers: item.headers,
        audioUrl: item.audioUrl ?? switchedFrom?.audioUrl,
      );
    }).toList();

    bool replaced = false;
    for (final existing in preservedTracks) {
      final key = _normUrl(existing.url);
      final isSwitched = (fromKey.isNotEmpty && key == fromKey) || identical(existing, switchedFrom);
      if (isSwitched) {
        replaced = true;
        for (final r in normalizedResolved) {
          appendTrack(r);
        }
        continue;
      }
      if (failedTrackUrls.contains(existing.url) || (key.isNotEmpty && normalizedFails.contains(key))) {
        continue;
      }
      appendTrack(existing);
    }
    if (!replaced) {
      for (final r in normalizedResolved) {
        appendTrack(r);
      }
    }

    merged.sort((a, b) => scoreTrack(b, 0).compareTo(scoreTrack(a, 0)));
    final nextCurrent = normalizedResolved.isNotEmpty ? normalizedResolved.first : null;
    return (tracks: merged, currentTrack: nextCurrent);
  }

  /// 从轨道池中移除已知失效源（绝不删除其他有效画质）
  static List<M3u8Track> pruneFailedTrack(List<M3u8Track> tracks, M3u8Track? failedTrack) {
    if (failedTrack == null) return tracks;
    final failKey = _normUrl(failedTrack.url);
    return tracks
        .where((t) => !identical(t, failedTrack) && !(failKey.isNotEmpty && _normUrl(t.url) == failKey))
        .toList();
  }

  /// 将并发竞速胜出结果转化为携带标准 UA 与规范化清晰度列表的轨道组
  static ({M3u8Track winnerTrack, List<M3u8Track> tracks, Map<String, String> headers}) buildTracksFromRaceWinner(
    MultiLineRaceWinner winner,
  ) {
    final headers = Map<String, String>.from(winner.headers);
    if (!headers.keys.any((key) => key.toLowerCase() == 'user-agent')) {
      headers['User-Agent'] = AppHttpClient.platformDefaultUa;
    }
    final winnerTrack = M3u8Track(
      label: M3u8QualityService.isGenericRouteLabel(winner.lineName)
          ? M3u8QualityService.resolveDisplayBadgeLabel(trackLabel: winner.lineName, trackUrl: winner.playUrl)
          : M3u8QualityService.sanitizeRouteLabel(winner.lineName),
      url: winner.playUrl,
      bandwidth: 0,
      isDefault: true,
      headers: headers,
      audioUrl: winner.audioUrl,
    );
    final winKey = _normUrl(winnerTrack.url);
    final tracks = [
      winnerTrack,
      ...winner.candidateTracks.where((t) => _normUrl(t.url) != winKey),
    ];
    return (winnerTrack: winnerTrack, tracks: tracks, headers: headers);
  }

  /// 将实际解码得到的宽高画质（4K/1080P/720P/360P）回写到当前激活轨道与列表
  static ({List<M3u8Track> tracks, M3u8Track? currentTrack, bool changed}) applyDecodedDimensionsToTracks({
    required List<M3u8Track> tracks,
    required M3u8Track? currentTrack,
    required int width,
    required int height,
  }) {
    final resLabel = M3u8QualityService.formatResolutionLabel(width, height);
    if (resLabel == null || currentTrack == null) {
      return (tracks: tracks, currentTrack: currentTrack, changed: false);
    }
    final resStr = '${width}x$height';
    final existingClean = M3u8QualityService.sanitizeRouteLabel(currentTrack.label);
    final keepFineLabel = existingClean.isNotEmpty &&
        !M3u8QualityService.isGenericRouteLabel(existingClean) &&
        existingClean.toUpperCase() != resLabel.toUpperCase() &&
        (existingClean == '原画' ||
            existingClean.toUpperCase().contains(resLabel.toUpperCase()) ||
            existingClean.contains('杜比') ||
            existingClean.contains('HDR'));
    final nextLabel = keepFineLabel
        ? existingClean
        : M3u8QualityService.resolveDisplayBadgeLabel(
            trackLabel: currentTrack.label,
            trackUrl: currentTrack.url,
            trackResolution: resStr,
            trackBandwidth: currentTrack.bandwidth,
            videoWidth: width,
            videoHeight: height,
          );
    if (currentTrack.label == nextLabel && currentTrack.resolution == resStr) {
      return (tracks: tracks, currentTrack: currentTrack, changed: false);
    }
    final updatedCurrent = M3u8Track(
      label: nextLabel,
      url: currentTrack.url,
      bandwidth: currentTrack.bandwidth,
      resolution: resStr,
      isDefault: currentTrack.isDefault,
      headers: currentTrack.headers,
      audioUrl: currentTrack.audioUrl,
    );
    final activeKey = _normUrl(currentTrack.url);
    final updatedList = tracks.map((t) {
      if (_normUrl(t.url) == activeKey) return updatedCurrent;
      return t;
    }).toList();
    return (tracks: updatedList, currentTrack: updatedCurrent, changed: true);
  }

  /// 在不影响主播放起播的前提下，节流探测其余候选线路的真实画质与可达性（失效源会被剔除）
  static Future<({Map<String, List<M3u8Track>> replacements, Set<String> failedUrls})> discoverRemainingTracks({
    required List<M3u8Track> candidateTracks,
    required M3u8Track? activeTrack,
    required Future<List<M3u8Track>> Function(M3u8Track track) resolveTrack,
    required Future<List<M3u8Track>> Function(String url, Map<String, String> headers) analyzeM3u8,
    Future<bool> Function(String url, Map<String, String> headers)? probePlayableStream,
    required bool Function(String url) isSensitiveAuthUrl,
    required bool Function() isCancelled,
    int maxConcurrentWorkers = 1,
    int maxTargetProbes = 4,
  }) async {
    final activeKey = activeTrack != null ? _normUrl(activeTrack.url) : '';
    final filtered = candidateTracks.where((t) {
      final key = _normUrl(t.url);
      if (key.isEmpty || key == activeKey) return false;
      if (t.audioUrl != null && t.audioUrl!.isNotEmpty) return false;
      if (isSensitiveAuthUrl(t.url)) return false;
      if (M3u8QualityService.instance.isBlockedOrDecommissioned(key)) return false;
      if (t.resolution != null && t.bandwidth > 0) return false;
      return true;
    }).toList();
    final targets = (maxTargetProbes > 0 && filtered.length > maxTargetProbes)
        ? filtered.sublist(0, maxTargetProbes)
        : filtered;

    if (targets.isEmpty) return (replacements: const <String, List<M3u8Track>>{}, failedUrls: const <String>{});

    final updates = <String, List<M3u8Track>>{};
    final failedUrls = <String>{};
    for (final t in candidateTracks) {
      final k = _normUrl(t.url);
      if (k.isNotEmpty && k != activeKey && M3u8QualityService.instance.isBlockedOrDecommissioned(k)) {
        failedUrls.add(t.url);
      }
    }
    var cursor = 0;
    final cap = maxConcurrentWorkers < 1 ? 1 : maxConcurrentWorkers;
    final workerCount = targets.length < cap ? targets.length : cap;
    await Future.wait(
      List.generate(workerCount, (_) async {
        while (cursor < targets.length && !isCancelled()) {
          final rawTrack = targets[cursor++];
          try {
            final List<M3u8Track>? resolved = await resolveTrack(rawTrack)
                .then<List<M3u8Track>?>((v) => v)
                .timeout(const Duration(seconds: 6), onTimeout: () => null);
            if (isCancelled()) return;
            if (resolved == null) continue;
            if (resolved.isEmpty) {
              failedUrls.add(rawTrack.url);
              continue;
            }

            final enriched = <M3u8Track>[];
            for (final item in resolved) {
              final clean = _normUrl(item.url);
              if (clean.isEmpty || M3u8QualityService.instance.isBlockedOrDecommissioned(clean)) {
                continue;
              }
              if (!isSensitiveAuthUrl(clean) && M3u8QualityService.instance.isM3u8(clean)) {
                final subTracks = await analyzeM3u8(clean, item.headers).timeout(
                  const Duration(seconds: 4),
                  onTimeout: () => const <M3u8Track>[],
                );
                if (isCancelled()) return;
                if (subTracks.isNotEmpty) {
                  for (final sub in subTracks) {
                    enriched.add(M3u8Track(
                      label: M3u8QualityService.resolveDisplayBadgeLabel(
                        trackLabel: sub.label,
                        trackUrl: sub.url,
                        trackResolution: sub.resolution,
                        trackBandwidth: sub.bandwidth,
                      ),
                      url: sub.url,
                      bandwidth: sub.bandwidth,
                      resolution: sub.resolution,
                      headers: sub.headers.isNotEmpty ? sub.headers : item.headers,
                    ));
                  }
                  continue;
                }
              }
              if (probePlayableStream != null && !isSensitiveAuthUrl(clean)) {
                final alive = await probePlayableStream(clean, item.headers);
                if (isCancelled()) return;
                if (!alive) continue;
              } else if (M3u8QualityService.instance.isM3u8(clean)) {
                continue;
              }
              final displayLbl = M3u8QualityService.resolveDisplayBadgeLabel(
                trackLabel: item.label,
                trackUrl: item.url,
                trackResolution: item.resolution,
                trackBandwidth: item.bandwidth,
              );
              enriched.add(M3u8Track(
                label: displayLbl,
                url: item.url,
                bandwidth: item.bandwidth,
                resolution: item.resolution,
                headers: item.headers,
                audioUrl: item.audioUrl ?? rawTrack.audioUrl,
              ));
            }
            if (enriched.isNotEmpty) {
              updates[rawTrack.url] = enriched;
            } else {
              failedUrls.add(rawTrack.url);
            }
          } catch (_) {
            failedUrls.add(rawTrack.url);
          }
        }
      }),
    );
    return (replacements: updates, failedUrls: failedUrls);
  }
}
