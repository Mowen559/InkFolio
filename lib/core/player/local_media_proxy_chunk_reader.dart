import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

typedef FastChunkRangeOpener = Future<HttpClientResponse> Function(String rangeHeader);

/// 本地代理 FastRange 分片读取与慢分片单点兜底重试助手
class LocalMediaProxyChunkReader {
  const LocalMediaProxyChunkReader._();

  /// 读取单个 upstream Range 分片，限制最大缓冲倍数并带 15s 单片读超时
  static Future<Uint8List> readChunkBytes({
    required HttpClientResponse response,
    required int chunkBytes,
    required Set<StreamSubscription<List<int>>> activeSubs,
    Duration readTimeout = const Duration(seconds: 15),
  }) async {
    final builder = BytesBuilder(copy: false);
    final done = Completer<void>();
    late final StreamSubscription<List<int>> sub;
    final timer = Timer(readTimeout, () {
      if (!done.isCompleted) {
        done.completeError(TimeoutException('FastRange chunk read timeout'));
      }
    });
    sub = response.listen(
      (d) {
        if (builder.length + d.length > chunkBytes * 4) {
          if (!done.isCompleted) done.completeError(StateError('FastRange chunk exceeded limit'));
          return;
        }
        builder.add(d);
      },
      onError: (Object e, StackTrace st) {
        if (!done.isCompleted) done.completeError(e, st);
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    activeSubs.add(sub);
    try {
      await done.future;
      return builder.takeBytes();
    } finally {
      timer.cancel();
      activeSubs.remove(sub);
      unawaited(sub.cancel().catchError((_) {}));
    }
  }

  /// 对顺序吐流游标处滞后的单个慢分片执行直连补片（最多重试 1 次），避免瞬间掐死整条播放流
  static Future<Uint8List?> rescueSingleChunk({
    required ({int start, int end}) segment,
    required FastChunkRangeOpener openChunk,
    required int chunkBytes,
    required Set<StreamSubscription<List<int>>> activeSubs,
    required bool Function() isAborted,
    Duration readTimeout = const Duration(seconds: 15),
  }) async {
    for (var attempt = 0; attempt < 2 && !isAborted(); attempt++) {
      HttpClientResponse? segRes;
      var listened = false;
      try {
        segRes = await openChunk('bytes=${segment.start}-${segment.end}').timeout(readTimeout);
        if (isAborted()) {
          try { unawaited(segRes.drain<void>().catchError((_) {})); } catch (_) {}
          return null;
        }
        if (segRes.statusCode != HttpStatus.partialContent && segRes.statusCode != HttpStatus.ok) {
          throw HttpException('Unexpected Range rescue status ${segRes.statusCode}');
        }
        listened = true;
        return await readChunkBytes(
          response: segRes,
          chunkBytes: chunkBytes,
          activeSubs: activeSubs,
          readTimeout: readTimeout,
        );
      } catch (_) {
        if (!listened && segRes != null) {
          try { unawaited(segRes.drain<void>().catchError((_) {})); } catch (_) {}
        }
      }
    }
    return null;
  }
}
