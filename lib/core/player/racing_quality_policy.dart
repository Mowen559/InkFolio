import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../router/parser/hiker_action_models.dart';
import '../toolkits/netdisk_account_store.dart';
import '../toolkits/netdisk_tvbox_extend_helper.dart';
import 'line_aggregator_helpers.dart';
import 'local_media_proxy_fast_range_helper.dart';
import 'local_media_proxy_relay_cache.dart';
import 'm3u8_quality_service.dart';
import 'player_stall_watchdog.dart';

/// 多线路并发赛马画质评估、响应体净化与宽限裁定工具
class RacingQualityPolicy {
  RacingQualityPolicy._();

  static final RegExp _badBodyPattern = RegExp(
    r'^(?:<!doctype\b|<html\b|<head\b|<title\b|<error\b)|404\s+not\s+found|403\s+forbidden|accessdenied|just\s+a\s+moment',
    caseSensitive: false,
  );

  /// 综合画质档位、带宽及线路关键字计算候选评分（严格保证 4K > 2K > 1080P > 720P > 480P > 未知 > 360P）
  static int scoreCandidateQuality({
    required String label,
    required String url,
    int rankIndex = 0,
    int bandwidth = 0,
  }) {
    final lowerLabel = label.toLowerCase();
    final lowerUrl = url.toLowerCase();
    final combined = '$lowerLabel $lowerUrl';
    final inferred = M3u8QualityService.inferQualityFromHint(
      label: label,
      url: url,
      bandwidth: bandwidth,
    );

    int tierScore;
    if (inferred == '8K') {
      tierScore = 1200;
    } else if (inferred == '4K') {
      tierScore = 1000;
    } else if (inferred == '2K') {
      tierScore = 800;
    } else if (inferred == '原画') {
      tierScore = 650;
    } else if (inferred == '1080P') {
      tierScore = 600;
    } else if (combined.contains('master')) {
      tierScore = 500;
    } else if (inferred == '720P') {
      tierScore = 400;
    } else if (inferred == '480P') {
      tierScore = 200;
    } else if (inferred == '360P' || combined.contains('标清') || combined.contains('流畅')) {
      tierScore = 50;
    } else {
      tierScore = 150;
    }

    int tieBreaker = LineAggregatorHelpers.calculateLineScore(label, rankIndex);
    if (bandwidth > 0) {
      tieBreaker += (bandwidth ~/ 250000).clamp(1, 60);
    }
    return tierScore + tieBreaker;
  }

  /// 校验探测响应字节与 Content-Type 是否为合法媒体流（过滤假 200 HTML/错误页）
  static bool isValidMediaProbeResponse(
    int statusCode,
    List<int>? data, {
    String? contentType,
  }) {
    if (statusCode != 200 && statusCode != 206) return false;
    if (data == null || data.isEmpty) return false;
    final ct = (contentType ?? '').toLowerCase();
    if (ct.contains('text/html') || ct.contains('application/xhtml')) {
      return false;
    }
    final preview = utf8
        .decode(data.take(256).toList(), allowMalformed: true)
        .trimLeft();
    if (preview.isEmpty) return false;
    return !_badBodyPattern.hasMatch(preview);
  }

  /// 带 Range 的流式探针（遇到 416 自动回退完整 GET，最多预览 2048 字节、1.1s 超时截断）
  static Future<({int statusCode, List<int>? data, String? contentType})> probeHttpStream(
    Dio dio,
    String finalUrl,
    Map<String, String> headers,
    CancelToken cancelToken,
  ) async {
    Future<({int statusCode, List<int>? data, String? contentType})> sendProbe({required bool withRange}) async {
      final response = await dio.get<ResponseBody>(
        finalUrl,
        options: Options(
          headers: {...headers, if (withRange) 'Range': 'bytes=0-2048'},
          responseType: ResponseType.stream,
          sendTimeout: const Duration(milliseconds: 1800),
          receiveTimeout: const Duration(milliseconds: 1800),
          validateStatus: (status) => status != null && status < 500,
        ),
        cancelToken: cancelToken,
      );
      final status = response.statusCode ?? 0;
      final ct = response.headers.value('content-type');
      final body = response.data;
      if (body == null) return (statusCode: status, data: null, contentType: ct);

      final isM3u8Candidate = finalUrl.toLowerCase().contains('.m3u8') ||
          (ct ?? '').toLowerCase().contains('mpegurl');
      final rawTotalBytes = LocalMediaProxyFastRangeHelper.parseContentRangeHeader(
            response.headers.value('content-range'),
          )?.total ??
          int.tryParse(response.headers.value('content-length') ?? '');
      if (rawTotalBytes != null && rawTotalBytes > 0) {
        rememberProbeTotalBytes(finalUrl, rawTotalBytes);
      }
      final maxBytes = isM3u8Candidate ? 32768 : 2048;
      final stopBytes = isM3u8Candidate ? 32768 : 1024;
      final preview = <int>[];
      final done = Completer<void>();
      var completedNaturally = false;
      final sub = body.stream.listen(
        (chunk) {
          if (preview.length < maxBytes && chunk.isNotEmpty) {
            preview.addAll(chunk.take(maxBytes - preview.length));
          }
          if ((preview.length >= stopBytes || status >= 400) && !done.isCompleted) {
            done.complete();
          }
        },
        onError: (_) { if (!done.isCompleted) done.complete(); },
        onDone: () { completedNaturally = true; if (!done.isCompleted) done.complete(); },
        cancelOnError: true,
      );
      await done.future.timeout(const Duration(milliseconds: 1100), onTimeout: () {});
      unawaited(sub.cancel().catchError((_) {}));
      if (isM3u8Candidate &&
          completedNaturally &&
          preview.isNotEmpty &&
          preview.length < maxBytes &&
          !PlayerStallWatchdog.isLikelyLiveUrl(finalUrl)) {
        var complete = status == 200;
        if (status == 206) {
          final cr = LocalMediaProxyFastRangeHelper.parseContentRangeHeader(
            response.headers.value('content-range'),
          );
          complete = cr != null && cr.start == 0 && cr.total != null && cr.end == cr.total! - 1;
        }
        if (complete) {
          final decoded = utf8.decode(preview, allowMalformed: true);
          final isMaster = decoded.contains('#EXT-X-STREAM-INF');
          final isLive = decoded.contains('#EXT-X-MEDIA-SEQUENCE') && !decoded.contains('#EXT-X-ENDLIST');
          if (decoded.contains('#EXTM3U') && !isMaster && !isLive) {
            LocalMediaProxyRelayCache.put(
              url: finalUrl,
              bytes: Uint8List.fromList(preview),
              contentType: ct ?? 'application/vnd.apple.mpegurl; charset=utf-8',
            );
          }
        }
      }
      return (statusCode: status, data: preview, contentType: ct);
    }

    const rangeRejectedStatuses = {400, 405, 416, 501};
    var res = await sendProbe(withRange: true);
    final isHtml403 = res.statusCode == 403 &&
        ((res.contentType ?? '').toLowerCase().contains('text/html') ||
            (res.data != null &&
                res.data!.isNotEmpty &&
                _badBodyPattern.hasMatch(utf8.decode(res.data!.take(256).toList(), allowMalformed: true).trimLeft())));
    final shouldFallbackFullGet = (rangeRejectedStatuses.contains(res.statusCode) || (res.statusCode == 403 && !isHtml403));
    if (shouldFallbackFullGet && !cancelToken.isCancelled) {
      res = await sendProbe(withRange: false);
    }
    return res;
  }

  static final Map<String, int> _probeTotalBytesCache = {};

  static void rememberProbeTotalBytes(String url, int totalBytes) {
    if (url.isEmpty || totalBytes <= 0) return;
    _probeTotalBytesCache[url] = totalBytes;
    if (_probeTotalBytesCache.length > 32) {
      _probeTotalBytesCache.remove(_probeTotalBytesCache.keys.first);
    }
  }

  static int? takeRememberedProbeTotalBytes(String url) => _probeTotalBytesCache[url];

  /// 依据探针实际响应头/正文（MP4 总大小、单层 M3U8 广告断层占比、编码线索）动态修正画质分
  static int evaluateProbeQualityBonus({
    required String url,
    List<int>? data,
    String? contentType,
    int? totalBytes,
  }) {
    final lowerUrl = url.toLowerCase();
    final ct = (contentType ?? '').toLowerCase();
    final bytes = totalBytes ?? _probeTotalBytesCache[url];
    final isM3u8 = lowerUrl.contains('.m3u8') || ct.contains('mpegurl');

    if (!isM3u8 && bytes != null && bytes > 10240) {
      const mb = 1024 * 1024;
      if (bytes >= 1500 * mb) return 320;
      if (bytes >= 700 * mb) return 220;
      if (bytes >= 350 * mb) return 90;
      if (bytes < 150 * mb) return -180;
    }

    if (isM3u8 && data != null && data.isNotEmpty) {
      final text = utf8.decode(data, allowMalformed: true);
      if (text.contains('#EXTM3U') && !text.contains('#EXT-X-STREAM-INF')) {
        final discCount = RegExp(r'#EXT-X-DISCONTINUITY\b').allMatches(text).length;
        final segCount = RegExp(r'#EXTINF:').allMatches(text).length;
        int delta = 0;
        if (discCount >= 2 && segCount > 0 && discCount * 4 >= segCount) delta -= 260;
        final lowerText = text.toLowerCase();
        if (lowerText.contains('2160p') || lowerText.contains('4k')) {
          delta += 220;
        } else if (lowerText.contains('1080p') || lowerText.contains('hevc') || lowerText.contains('h265')) {
          delta += 140;
        }
        return delta;
      }
    }
    return 0;
  }

  /// 分层抽样精选竞速目标：兼顾高分主选线与未标明清晰度的“黑马”候选线（默认 4 路）
  static List<int> selectStratifiedIndices({
    required List<int> scoredIndices,
    required int maxCount,
    required int Function(int index) baseScoreOf,
  }) {
    if (scoredIndices.length <= maxCount) return List<int>.of(scoredIndices);
    final selected = <int>[];
    for (final idx in scoredIndices) {
      if (selected.length >= (maxCount - 1).clamp(1, maxCount)) break;
      selected.add(idx);
    }
    // 为最后 1 个名额优先挑选尚未被标签占位的未定级/中性黑马线路（避免前 N 全是带营销词的糊源）
    final darkHorse = scoredIndices.cast<int?>().firstWhere(
          (idx) => idx != null && !selected.contains(idx) && baseScoreOf(idx) >= 100 && baseScoreOf(idx) < 400,
          orElse: () => null,
        );
    if (darkHorse != null && selected.length < maxCount) {
      selected.add(darkHorse);
    } else {
      for (final idx in scoredIndices) {
        if (selected.length >= maxCount) break;
        if (!selected.contains(idx)) selected.add(idx);
      }
    }
    return selected;
  }
}

class _RaceCandidateState<T> {
  T item;
  int score;
  bool unresolved;
  bool settled = false;
  bool succeeded = false;

  _RaceCandidateState(this.item, this.score, {this.unresolved = false});
}

/// 画质感知竞速裁定器：
/// - 最高分在途候选项一旦就绪，零等待直接胜出；
/// - 若低分候选项先就绪且仍有更高分项或未完成探针定级的在途项，给予动态宽限窗口等待高质线；
/// - 高分项全部失败或宽限超时，立即推选已就绪的最高分候选，确保毫秒级起播；
/// - 全部候选均失败时立即触发 [onAllFailed]，避免空等整体超时。
class RaceQualityArbiter<T> {
  final int graceWindowMs;
  final int requiredPreferredScore;
  final void Function(T winner) onWinner;
  final void Function()? onAllFailed;
  final List<_RaceCandidateState<T>> _states = [];
  Timer? _graceTimer;
  bool _completed = false;
  bool _sealed = false;

  RaceQualityArbiter({
    this.graceWindowMs = 240,
    this.requiredPreferredScore = 0,
    required this.onWinner,
    this.onAllFailed,
  });

  int addCandidate(T item, int score, {bool unresolved = false}) {
    final idx = _states.length;
    _states.add(_RaceCandidateState<T>(item, score, unresolved: unresolved));
    return idx;
  }

  /// 更新指定槽位的实际解析载荷与画质分（如 lazyRule 求值后暴露 4K/1080P URL）
  void updateCandidate(int index, T item, int score, {bool unresolved = false}) {
    if (_completed || index < 0 || index >= _states.length) return;
    _states[index].item = item;
    _states[index].score = score;
    _states[index].unresolved = unresolved;
  }

  void sealCandidates() {
    _sealed = true;
    _evaluate();
  }

  void markSuccess(int index) {
    if (_completed || index < 0 || index >= _states.length) return;
    final target = _states[index];
    target.settled = true;
    target.succeeded = true;
    _evaluate();
  }

  void markFailed(int index) {
    if (_completed || index < 0 || index >= _states.length) return;
    _states[index].settled = true;
    _evaluate();
  }

  void _evaluate() {
    if (_completed) return;
    _RaceCandidateState<T>? bestReady;
    for (final s in _states) {
      if (s.succeeded && (bestReady == null || s.score > bestReady.score)) {
        bestReady = s;
      }
    }
    if (bestReady == null) {
      if (_sealed && _states.isNotEmpty && _states.every((s) => s.settled)) {
        _completed = true;
        _graceTimer?.cancel();
        _graceTimer = null;
        onAllFailed?.call();
      }
      return;
    }

    final waitThreshold = requiredPreferredScore > 600 ? requiredPreferredScore : 600;
    final hasHigherPending = _states.any(
      (s) =>
          !s.settled &&
          (s.score > bestReady!.score ||
              (s.unresolved && bestReady.score < waitThreshold)),
    );

    if (!hasHigherPending || graceWindowMs <= 0) {
      _promote(bestReady.item);
      return;
    }

    _graceTimer ??= Timer(Duration(milliseconds: graceWindowMs), () {
      if (_completed) return;
      _RaceCandidateState<T>? fallbackBest;
      for (final s in _states) {
        if (s.succeeded && (fallbackBest == null || s.score > fallbackBest.score)) {
          fallbackBest = s;
        }
      }
      if (fallbackBest != null) {
        _promote(fallbackBest.item);
      }
    });
  }

  void _promote(T winner) {
    if (_completed) return;
    _completed = true;
    _graceTimer?.cancel();
    _graceTimer = null;
    onWinner(winner);
  }

  void dispose() {
    _completed = true;
    _graceTimer?.cancel();
    _graceTimer = null;
  }
}

extension RacingAuthFilter on RacingQualityPolicy {
  static List<HikerPlaybackEntry> filterPreferredAuthEntries(
    List<HikerPlaybackEntry> entries,
  ) {
    if (entries.length <= 1 || !NetdiskAccountStore.hasLoadedMemoryCache) {
      return entries;
    }
    final usable = entries
        .where(
          (e) => !NetdiskTvboxExtendHelper.isUnauthenticatedTarget(
            label: e.label,
            url: e.rawUrl ?? e.url,
          ),
        )
        .toList();
    return usable.isNotEmpty ? usable : entries;
  }

  static bool isLoopbackProxyUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return false;
    final host = uri.host.toLowerCase();
    return host == '127.0.0.1' || host == 'localhost' || host == '::1' || host == '10.0.2.2';
  }

  static List<M3u8Track> toCandidateTracks(List<HikerPlaybackEntry> entries) => [
        for (var i = 0; i < entries.length; i++)
          M3u8Track(
            label: entries[i].label,
            url: entries[i].url,
            bandwidth: 0,
            isDefault: i == 0,
            headers: entries[i].headers,
            audioUrl: entries[i].audioUrl,
          ),
      ];
}
