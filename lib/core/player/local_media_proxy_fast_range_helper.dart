import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'local_media_proxy_chunk_reader.dart';
import 'local_media_proxy_redirect_helper.dart';

typedef _RangeMeta = ({int totalBytes, String? contentType, DateTime expiresAt});

typedef FastChunkOpener = Future<HttpClientResponse> Function(String rangeHeader);

/// 本地代理多线程并发 Range 预读转发助手（对应海阔 `#fastPlayMode##threads=N#`）
///
/// 对支持 `206 Partial Content` 的大体积 HTTP 直链（如网盘原画下载或大文件）维护有界滑动窗口并发分片预读，
/// 严格按字节序零落盘吐给播放器，客户端断开或 seek 时立即中止所有在途分片连接。
class LocalMediaProxyFastRangeHelper {
  LocalMediaProxyFastRangeHelper._();

  static final RegExp _fastPlayReg = RegExp(r'#fastPlayMode#', caseSensitive: false);
  static final RegExp _threadsReg = RegExp(r'#threads=(\d+)#', caseSensitive: false);
  static final RegExp _contentRangeReg = RegExp(r'^bytes\s+(\d+)-(\d+)/(\d+|\*)', caseSensitive: false);
  static final RegExp _reqRangeReg = RegExp(r'^bytes=(\d+)-(\d*)', caseSensitive: false);

  static const int defaultThreads = 8;
  static const int minThreads = 2;
  static const int maxThreads = 12;
  static const int maxRuntimeWorkers = 6;
  static const int maxWindowChunksCap = 12;
  static const int defaultChunkBytes = 512 * 1024;
  static const int minParallelTotalBytes = 1024 * 1024;
  static const int _maxMetaCacheEntries = 64;
  static const Duration _metaCacheTtl = Duration(minutes: 5);
  static final LinkedHashMap<String, _RangeMeta> _rangeMetaCache = LinkedHashMap();

  @visibleForTesting
  static void clearMetadataCacheForTesting() => _rangeMetaCache.clear();

  static _RangeMeta? _peekRangeMeta(String key, [DateTime? now]) {
    if (key.isEmpty) return null;
    final hit = _rangeMetaCache[key];
    if (hit == null) return null;
    if ((now ?? DateTime.now()).isAfter(hit.expiresAt)) {
      _rangeMetaCache.remove(key);
      return null;
    }
    _rangeMetaCache.remove(key);
    _rangeMetaCache[key] = hit;
    return hit;
  }

  static void _rememberRangeMeta(String key, int totalBytes, String? contentType, [DateTime? now]) {
    if (key.isEmpty || totalBytes < minParallelTotalBytes) return;
    _rangeMetaCache.remove(key);
    _rangeMetaCache[key] = (
      totalBytes: totalBytes,
      contentType: contentType,
      expiresAt: (now ?? DateTime.now()).add(_metaCacheTtl),
    );
    while (_rangeMetaCache.length > _maxMetaCacheEntries) {
      _rangeMetaCache.remove(_rangeMetaCache.keys.first);
    }
  }

  /// 解析海阔 `#fastPlayMode#` / `#threads=N#` 并发线程数；未声明时返回 null
  static int? parseFastPlayThreads(String rawUrl) {
    final tMatch = _threadsReg.firstMatch(rawUrl);
    final hasFast = _fastPlayReg.hasMatch(rawUrl);
    if (!hasFast && tMatch == null) return null;
    final parsed = int.tryParse(tMatch?.group(1) ?? '') ?? defaultThreads;
    return parsed.clamp(minThreads, maxThreads);
  }

  static String stripFastPlayTags(String rawUrl) =>
      rawUrl.replaceAll(_fastPlayReg, '').replaceAll(_threadsReg, '').trim();

  static ({int start, int? end}) parseRangeRequestHeader(String? header) {
    if (header == null || header.trim().isEmpty) return (start: 0, end: null);
    final m = _reqRangeReg.firstMatch(header.trim());
    if (m == null) return (start: 0, end: null);
    final s = int.tryParse(m.group(1) ?? '') ?? 0;
    final eRaw = m.group(2) ?? '';
    final e = eRaw.isNotEmpty ? int.tryParse(eRaw) : null;
    return (start: s < 0 ? 0 : s, end: (e != null && e >= s) ? e : null);
  }

  static ({int start, int end, int? total})? parseContentRangeHeader(String? header) {
    if (header == null || header.trim().isEmpty) return null;
    final m = _contentRangeReg.firstMatch(header.trim());
    if (m == null) return null;
    final start = int.tryParse(m.group(1) ?? '');
    final end = int.tryParse(m.group(2) ?? '');
    if (start == null || end == null || end < start) return null;
    final totalStr = m.group(3) ?? '*';
    final total = totalStr == '*' ? null : int.tryParse(totalStr);
    return (start: start, end: end, total: total);
  }

  static int resolveChunkBytes({int chunkBytes = defaultChunkBytes, int? requestedSpan}) {
    if (requestedSpan == null || requestedSpan <= 0) return chunkBytes;
    return requestedSpan < chunkBytes ? requestedSpan : chunkBytes;
  }

  /// 执行首片探测，若上游支持 206 且总长充足，则并发预读后续分片并按序流式转发
  static Future<void> serveFastRangeStream({
    required HttpRequest clientReq,
    required FastChunkOpener openChunk,
    int threads = defaultThreads,
    int chunkBytes = defaultChunkBytes,
    Future<void> Function(HttpClientResponse res)? onFallbackNonRange,
    @visibleForTesting Duration waitTickTimeout = const Duration(seconds: 20),
    @visibleForTesting Duration chunkReadTimeout = const Duration(seconds: 15),
  }) async {
    final workerCount = threads.clamp(minThreads, maxRuntimeWorkers);
    final windowLimit = (workerCount * 2).clamp(minThreads * 2, maxWindowChunksCap);
    final rawReqRange = clientReq.headers.value(HttpHeaders.rangeHeader);
    final hasExplicitRange = rawReqRange != null && rawReqRange.trim().isNotEmpty;
    final parsedReq = parseRangeRequestHeader(rawReqRange);
    final reqStart = parsedReq.start;
    final reqEnd = parsedReq.end;
    final requestedSpan = reqEnd != null ? (reqEnd - reqStart + 1) : null;
    final firstSpan = resolveChunkBytes(chunkBytes: chunkBytes, requestedSpan: requestedSpan);
    final probeEnd = reqStart + firstSpan - 1;
    final cacheKey = (clientReq.uri.queryParameters['url'] ?? '').trim();
    final cachedMeta = (hasExplicitRange && reqStart > 0 && cacheKey.isNotEmpty)
        ? _peekRangeMeta(cacheKey)
        : null;

    var aborted = false;
    final activeSubs = <StreamSubscription<List<int>>>{};
    final bufferedChunks = <int, Uint8List>{};
    final failedChunks = <int>{};
    var nextToDispatch = 0;
    var nextToFlush = 0;
    final readyNotify = ValueNotifier<int>(0);
    final flushNotify = ValueNotifier<int>(0);
    var notifyDisposed = false;
    void notifyReady() {
      if (!notifyDisposed) readyNotify.value++;
    }
    void notifyFlush() {
      if (!notifyDisposed) flushNotify.value++;
    }
    void disposeNotifiers() {
      if (notifyDisposed) return;
      notifyDisposed = true;
      readyNotify.dispose();
      flushNotify.dispose();
    }
    Object? fatalErr;

    List<({int start, int end})> buildChunks(int startOffset, int endOffset) {
      final list = <({int start, int end})>[];
      var c = startOffset;
      while (c <= endOffset) {
        final ce = (c + chunkBytes - 1) <= endOffset ? (c + chunkBytes - 1) : endOffset;
        list.add((start: c, end: ce));
        c = ce + 1;
      }
      return list;
    }

    Future<void> waitForWindowAdvance() async {
      final gate = Completer<void>();
      void onFlush() {
        if (aborted || fatalErr != null || (nextToDispatch - nextToFlush < windowLimit)) {
          if (!gate.isCompleted) gate.complete();
        }
      }
      flushNotify.addListener(onFlush);
      onFlush();
      try {
        await gate.future.timeout(const Duration(seconds: 2), onTimeout: () {});
      } finally {
        flushNotify.removeListener(onFlush);
      }
    }

    Future<Uint8List> readChunkBytes(HttpClientResponse r) => LocalMediaProxyChunkReader.readChunkBytes(
          response: r,
          chunkBytes: chunkBytes,
          activeSubs: activeSubs,
          readTimeout: chunkReadTimeout,
        );

    Future<void> runWorkersFor(List<({int start, int end})> targetChunks) async {
      Future<void> runOne() async {
        while (!aborted && fatalErr == null) {
          if (nextToDispatch >= targetChunks.length) return;
          if (nextToDispatch - nextToFlush >= windowLimit) {
            await waitForWindowAdvance();
            continue;
          }
          final idx = nextToDispatch++;
          final seg = targetChunks[idx];
          Uint8List? data;
          for (var attempt = 0; attempt < 2 && !aborted; attempt++) {
            HttpClientResponse? segRes;
            var listened = false;
            try {
              segRes = await openChunk('bytes=${seg.start}-${seg.end}').timeout(chunkReadTimeout);
              if (aborted) {
                try { unawaited(segRes.drain<void>().catchError((_) {})); } catch (_) {}
                return;
              }
              if (segRes.statusCode != HttpStatus.partialContent && segRes.statusCode != HttpStatus.ok) {
                throw HttpException('Unexpected Range status ${segRes.statusCode}');
              }
              listened = true;
              data = await readChunkBytes(segRes);
              break;
            } catch (_) {
              if (!listened && segRes != null) {
                try { unawaited(segRes.drain<void>().catchError((_) {})); } catch (_) {}
              }
              if (attempt == 1 && !aborted) {
                failedChunks.add(idx);
                notifyReady();
              }
            }
          }
          if (data != null && !aborted) {
            bufferedChunks[idx] = data;
            notifyReady();
          }
        }
      }
      final count = workerCount < targetChunks.length ? workerCount : targetChunks.length;
      await Future.wait(List.generate(count, (_) => runOne()));
    }

    List<({int start, int end})>? specChunks;
    Future<void>? specWorkersFuture;
    final firstFuture = openChunk('bytes=$reqStart-$probeEnd');
    if (cachedMeta != null && cachedMeta.totalBytes >= minParallelTotalBytes) {
      final specEnd = (reqEnd != null && reqEnd < cachedMeta.totalBytes)
          ? reqEnd
          : (cachedMeta.totalBytes - 1);
      if (specEnd > probeEnd) {
        specChunks = buildChunks(probeEnd + 1, specEnd);
        specWorkersFuture = runWorkersFor(specChunks);
      }
    }

    final firstRes = await firstFuture;
    final firstContentType = firstRes.headers.contentType?.toString().toLowerCase() ?? '';
    final parsedCr = parseContentRangeHeader(firstRes.headers.value(HttpHeaders.contentRangeHeader));
    final totalBytes = parsedCr?.total;
    final isM3u8 = firstContentType.contains('mpegurl') || firstContentType.contains('x-mpegurl');
    final isNonMediaText = firstContentType.contains('text/html') ||
        firstContentType.contains('application/json') ||
        firstContentType.contains('application/xml');

    if (firstRes.statusCode != HttpStatus.partialContent ||
        isM3u8 ||
        isNonMediaText ||
        totalBytes == null ||
        totalBytes < minParallelTotalBytes ||
        parsedCr == null ||
        parsedCr.start != reqStart) {
      if (specWorkersFuture != null) {
        aborted = true;
        notifyFlush();
        unawaited(specWorkersFuture.catchError((_) {}));
      }
      _rangeMetaCache.remove(cacheKey);
      disposeNotifiers();
      if (firstRes.statusCode >= 400 || isNonMediaText) {
        final cdnErr = firstRes.headers.value('x-tengine-error') ?? '';
        debugPrint(
          '[LocalMediaProxyFastRange] 探测异常/退回单流: status=${firstRes.statusCode}${cdnErr.isNotEmpty ? " ($cdnErr)" : ""}, ct=$firstContentType, host=${clientReq.uri.queryParameters['url'] ?? ''}',
        );
      }
      if (onFallbackNonRange != null) {
        await onFallbackNonRange(firstRes);
      } else {
        await LocalMediaProxyRedirectHelper.pipeWithBackpressure(firstRes, clientReq);
      }
      return;
    }

    final rawCt = firstRes.headers.value(HttpHeaders.contentTypeHeader);
    _rememberRangeMeta(cacheKey, totalBytes, rawCt);

    final effectiveEnd = (reqEnd != null && reqEnd < totalBytes) ? reqEnd : (totalBytes - 1);
    final totalOutLen = effectiveEnd - reqStart + 1;
    if (effectiveEnd <= parsedCr.end || totalOutLen <= firstSpan) {
      if (specWorkersFuture != null) {
        aborted = true;
        notifyFlush();
        unawaited(specWorkersFuture.catchError((_) {}));
      }
      disposeNotifiers();
      await _writeSinglePartialOrFullResponse(
        clientReq: clientReq,
        firstRes: firstRes,
        hasExplicitRange: hasExplicitRange,
        reqStart: reqStart,
        effectiveEnd: effectiveEnd,
        totalBytes: totalBytes,
      );
      return;
    }

    final res = clientReq.response;
    res.bufferOutput = false;
    res.statusCode = hasExplicitRange ? HttpStatus.partialContent : HttpStatus.ok;
    if (hasExplicitRange) {
      res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $reqStart-$effectiveEnd/$totalBytes');
    }
    res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    res.headers.set(HttpHeaders.contentLengthHeader, totalOutLen.toString());
    if (rawCt != null && rawCt.isNotEmpty) res.headers.set(HttpHeaders.contentTypeHeader, rawCt);
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.headers.set('Access-Control-Allow-Headers', '*');

    void Function()? abortPendingStep;
    unawaited(res.done.then((_) {
      aborted = true;
      abortPendingStep?.call();
      notifyFlush();
      notifyReady();
      for (final sub in List<StreamSubscription<List<int>>>.of(activeSubs)) {
        unawaited(sub.cancel().catchError((_) {}));
      }
      activeSubs.clear();
    }, onError: (_) {
      aborted = true;
      abortPendingStep?.call();
      notifyFlush();
      notifyReady();
    }));

    late final List<({int start, int end})> chunks;
    late final Future<void> workersFuture;
    final canReuseSpec = specWorkersFuture != null &&
        specChunks != null &&
        cachedMeta?.totalBytes == totalBytes &&
        parsedCr.end == probeEnd;
    if (canReuseSpec) {
      chunks = specChunks;
      workersFuture = specWorkersFuture;
    } else {
      if (specWorkersFuture != null) {
        aborted = true;
        notifyFlush();
        await specWorkersFuture.catchError((_) {});
        aborted = false;
        bufferedChunks.clear();
        nextToDispatch = 0;
        nextToFlush = 0;
        fatalErr = null;
      }
      chunks = buildChunks(parsedCr.end + 1, effectiveEnd);
      workersFuture = runWorkersFor(chunks);
    }

    try {
      // 1. 直接流式写出 chunk 0 (firstRes) 并按 64KB 周期冲刷
      final firstDone = Completer<void>();
      abortPendingStep = () {
        if (!firstDone.isCompleted) firstDone.complete();
      };
      var firstUnflushed = 0;
      var firstFlushedOnce = false;
      var firstFlushing = false;
      late final StreamSubscription<List<int>> firstSub;
      firstSub = firstRes.listen(
        (data) {
          if (aborted) return;
          try {
            res.add(data);
          } catch (_) {
            aborted = true;
            if (!firstDone.isCompleted) firstDone.complete();
            return;
          }
          firstUnflushed += data.length;
          if (!firstFlushing && (!firstFlushedOnce || firstUnflushed >= 65536)) {
            firstFlushing = true;
            firstFlushedOnce = true;
            firstUnflushed = 0;
            firstSub.pause();
            res.flush().then((_) {
              firstFlushing = false;
              if (!aborted) firstSub.resume();
            }, onError: (_) {
              aborted = true;
              if (!firstDone.isCompleted) firstDone.complete();
            });
          }
        },
        onError: (Object e, StackTrace st) {
          if (!firstDone.isCompleted) firstDone.completeError(e, st);
        },
        onDone: () {
          if (!firstDone.isCompleted) firstDone.complete();
        },
        cancelOnError: true,
      );
      activeSubs.add(firstSub);
      try {
        await firstDone.future;
      } finally {
        abortPendingStep = null;
        activeSubs.remove(firstSub);
        unawaited(firstSub.cancel().catchError((_) {}));
      }
      if (!aborted) await res.flush();

      // 2. 按顺序吐出并发预取到的分片 [0 .. chunks.length - 1]
      var emptyWaitTicks = 0;
      var rescuedSlowChunk = false;
      while (nextToFlush < chunks.length && !aborted && fatalErr == null) {
        final readyBytes = bufferedChunks.remove(nextToFlush);
        if (readyBytes == null) {
          final chunkKnownFailed = failedChunks.remove(nextToFlush);
          if (chunkKnownFailed || ++emptyWaitTicks > 2) {
            if (!rescuedSlowChunk) {
              rescuedSlowChunk = true;
              final rescued = await LocalMediaProxyChunkReader.rescueSingleChunk(
                segment: chunks[nextToFlush],
                openChunk: openChunk,
                chunkBytes: chunkBytes,
                activeSubs: activeSubs,
                isAborted: () => aborted,
                readTimeout: chunkReadTimeout,
              );
              if (rescued != null && !aborted) {
                res.add(rescued);
                await res.flush();
                nextToFlush++;
                emptyWaitTicks = 0;
                rescuedSlowChunk = false;
                notifyFlush();
                continue;
              }
            }
            fatalErr ??= TimeoutException('FastRange next chunk stall timeout');
            break;
          }
          final waitCompleter = Completer<void>();
          void listener() {
            if (aborted || fatalErr != null || bufferedChunks.containsKey(nextToFlush) || failedChunks.contains(nextToFlush)) {
              if (!waitCompleter.isCompleted) waitCompleter.complete();
            }
          }
          readyNotify.addListener(listener);
          if (bufferedChunks.containsKey(nextToFlush) || failedChunks.contains(nextToFlush) || aborted || fatalErr != null) {
            if (!waitCompleter.isCompleted) waitCompleter.complete();
          }
          await waitCompleter.future.timeout(waitTickTimeout, onTimeout: () {});
          readyNotify.removeListener(listener);
          continue;
        }
        emptyWaitTicks = 0;
        rescuedSlowChunk = false;
        res.add(readyBytes);
        await res.flush();
        nextToFlush++;
        notifyFlush();
      }
      if (fatalErr != null && !aborted) {
        debugPrint('[LocalMediaProxyFastRange] 并发分片拉取中止: $fatalErr');
      }
    } finally {
      abortPendingStep = null;
      aborted = true;
      notifyFlush();
      disposeNotifiers();
      unawaited(workersFuture.catchError((_) {}));
      try {
        await res.close();
      } catch (_) {}
    }
  }

  static Future<void> _writeSinglePartialOrFullResponse({
    required HttpRequest clientReq,
    required HttpClientResponse firstRes,
    required bool hasExplicitRange,
    required int reqStart,
    required int effectiveEnd,
    required int totalBytes,
  }) async {
    if (hasExplicitRange) {
      await LocalMediaProxyRedirectHelper.pipeWithBackpressure(firstRes, clientReq);
      return;
    }
    clientReq.response.statusCode = HttpStatus.ok;
    clientReq.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    clientReq.response.headers.set(HttpHeaders.contentLengthHeader, (effectiveEnd - reqStart + 1).toString());
    final rawCt = firstRes.headers.value(HttpHeaders.contentTypeHeader);
    if (rawCt != null && rawCt.isNotEmpty) {
      clientReq.response.headers.set(HttpHeaders.contentTypeHeader, rawCt);
    }
    await LocalMediaProxyRedirectHelper.pipeWithBackpressure(firstRes, clientReq);
  }
}
