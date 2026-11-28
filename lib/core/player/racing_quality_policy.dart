import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'line_aggregator_helpers.dart';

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

    int tierScore;
    if (combined.contains('4k') || combined.contains('2160') || combined.contains('uhd')) {
      tierScore = 1000;
    } else if (combined.contains('2k') || combined.contains('1440')) {
      tierScore = 800;
    } else if (combined.contains('1080') || combined.contains('蓝光') || combined.contains('fhd')) {
      tierScore = 600;
    } else if (combined.contains('720') || combined.contains('超清')) {
      tierScore = 400;
    } else if (combined.contains('540') || combined.contains('480')) {
      tierScore = 200;
    } else if (combined.contains('360') || combined.contains('标清') || combined.contains('流畅')) {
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

      final preview = <int>[];
      final done = Completer<void>();
      final sub = body.stream.listen(
        (chunk) {
          if (preview.length < 2048 && chunk.isNotEmpty) preview.addAll(chunk.take(2048 - preview.length));
          if ((preview.length >= 1024 || status >= 400) && !done.isCompleted) done.complete();
        },
        onError: (_) { if (!done.isCompleted) done.complete(); },
        onDone: () { if (!done.isCompleted) done.complete(); },
        cancelOnError: true,
      );
      await done.future.timeout(const Duration(milliseconds: 1100), onTimeout: () {});
      unawaited(sub.cancel().catchError((_) {}));
      return (statusCode: status, data: preview, contentType: ct);
    }

    const rangeRejectedStatuses = {400, 403, 405, 416, 501};
    var res = await sendProbe(withRange: true);
    if (rangeRejectedStatuses.contains(res.statusCode) &&
        !cancelToken.isCancelled) {
      res = await sendProbe(withRange: false);
    }
    return res;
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
/// - 若低分候选项先就绪且仍有更高分项或未解析出画质的在途项，给予短宽限窗口等待高质线；
/// - 高分项全部失败或宽限超时，立即推选已就绪的最高分候选，确保毫秒级起播；
/// - 全部候选均失败时立即触发 [onAllFailed]，避免空等整体超时。
class RaceQualityArbiter<T> {
  final int graceWindowMs;
  final void Function(T winner) onWinner;
  final void Function()? onAllFailed;
  final List<_RaceCandidateState<T>> _states = [];
  Timer? _graceTimer;
  bool _completed = false;
  bool _sealed = false;

  RaceQualityArbiter({
    this.graceWindowMs = 200,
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

    final hasHigherPending = _states.any(
      (s) =>
          !s.settled &&
          (s.score > bestReady!.score ||
              (s.unresolved && bestReady.score < 600)),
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
