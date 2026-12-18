import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'chunk_lru_cache.dart';

/// 当远程服务器不支持 HTTP Range 或无法确定总字节长度时抛出
class RangeNotSupportedException implements Exception {
  final String message;
  const RangeNotSupportedException(this.message);
  @override
  String toString() => 'RangeNotSupportedException: $message';
}

/// 协议无关的只读随机字节读取抽象（本地文件 / HTTP Range / 内存缓冲统一接口）
abstract class RangeByteSource {
  int get totalLength;

  /// 读取闭区间 `[start, endInclusive]` 内的字节
  Future<Uint8List> readRange(int start, int endInclusive);

  Future<void> close() async {}
}

/// 内存字节数据源（适用于小媒体缓冲或单测夹具）
class MemoryRangeByteSource extends RangeByteSource {
  final Uint8List _bytes;
  MemoryRangeByteSource(this._bytes);

  @override
  int get totalLength => _bytes.length;

  @override
  Future<Uint8List> readRange(int start, int endInclusive) async {
    if (_bytes.isEmpty || start > endInclusive || start < 0 || start >= _bytes.length) {
      return Uint8List(0);
    }
    final clampedEnd = math.min(endInclusive, _bytes.length - 1);
    return Uint8List.sublistView(_bytes, start, clampedEnd + 1);
  }
}

/// 本地文件随机读取源，内部串行化文件游标操作以保证并发安全
class FileRangeByteSource extends RangeByteSource {
  final RandomAccessFile _raf;
  @override
  final int totalLength;
  Future<void> _ioChain = Future<void>.value();
  bool _closed = false;

  FileRangeByteSource._(this._raf, this.totalLength);

  static Future<FileRangeByteSource> open(String path) async {
    final raf = await File(path).open(mode: FileMode.read);
    final len = await raf.length();
    return FileRangeByteSource._(raf, len);
  }

  @override
  Future<Uint8List> readRange(int start, int endInclusive) {
    if (_closed || totalLength <= 0 || start > endInclusive || start < 0 || start >= totalLength) {
      return Future.value(Uint8List(0));
    }
    final clampedEnd = math.min(endInclusive, totalLength - 1);
    final count = clampedEnd - start + 1;
    final completer = Completer<Uint8List>();
    _ioChain = _ioChain.then((_) async {
      if (_closed) {
        completer.complete(Uint8List(0));
        return;
      }
      await _raf.setPosition(start);
      final data = await _raf.read(count);
      completer.complete(data);
    }).catchError((Object e, StackTrace st) {
      if (!completer.isCompleted) completer.completeError(e, st);
    });
    return completer.future;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _ioChain.catchError((_) {});
    await _raf.close();
  }
}

/// 对齐固定块大小并带并发请求合并与有界 LRU 缓存的包装数据源
class CachedChunkByteSource extends RangeByteSource {
  final RangeByteSource _inner;
  final ChunkLruCache _cache;
  final String cacheNamespace;
  final int chunkSize;
  final Map<int, Future<Uint8List>> _inflightChunks = {};

  CachedChunkByteSource({
    required RangeByteSource inner,
    required ChunkLruCache cache,
    required this.cacheNamespace,
    this.chunkSize = 256 * 1024,
  })  : _inner = inner,
        _cache = cache;

  @override
  int get totalLength => _inner.totalLength;

  Future<Uint8List> _readChunk(int chunkIdx) {
    final key = '$cacheNamespace#$chunkIdx';
    final cached = _cache.get(key);
    if (cached != null) return Future.value(cached);

    final inflight = _inflightChunks[chunkIdx];
    if (inflight != null) return inflight;

    final start = chunkIdx * chunkSize;
    final end = math.min(totalLength - 1, start + chunkSize - 1);
    final future = _inner.readRange(start, end).then((bytes) {
      if (bytes.isNotEmpty) {
        _cache.put(key, bytes);
      }
      return bytes;
    }).whenComplete(() {
      // 使用 void 代码块避免 arrow 返回被移除的 Future 导致 whenComplete 自死锁
      _inflightChunks.remove(chunkIdx);
    });

    _inflightChunks[chunkIdx] = future;
    return future;
  }

  @override
  Future<Uint8List> readRange(int start, int endInclusive) async {
    if (totalLength <= 0 || start > endInclusive || start < 0 || start >= totalLength) {
      return Uint8List(0);
    }
    final clampedEnd = math.min(endInclusive, totalLength - 1);
    final firstChunk = start ~/ chunkSize;
    final lastChunk = clampedEnd ~/ chunkSize;

    if (firstChunk == lastChunk) {
      final block = await _readChunk(firstChunk);
      final chunkStart = firstChunk * chunkSize;
      final relStart = start - chunkStart;
      final relEnd = math.min(block.length, clampedEnd - chunkStart + 1);
      if (relStart >= relEnd) return Uint8List(0);
      return Uint8List.sublistView(block, relStart, relEnd);
    }

    final totalOut = clampedEnd - start + 1;
    final out = Uint8List(totalOut);
    var writePos = 0;
    for (var idx = firstChunk; idx <= lastChunk; idx++) {
      final block = await _readChunk(idx);
      final chunkStart = idx * chunkSize;
      final sliceStart = idx == firstChunk ? (start - chunkStart) : 0;
      final sliceEnd = idx == lastChunk ? math.min(block.length, clampedEnd - chunkStart + 1) : block.length;
      if (sliceEnd > sliceStart) {
        final len = sliceEnd - sliceStart;
        out.setRange(writePos, writePos + len, block, sliceStart);
        writePos += len;
      }
    }
    return writePos == totalOut ? out : Uint8List.sublistView(out, 0, writePos);
  }

  @override
  Future<void> close() async {
    _cache.evictByPrefix('$cacheNamespace#');
    await _inner.close();
  }
}

/// 基于 HTTP Range 的远程随机读取字节源（探活失败即抛出 [RangeNotSupportedException]）
class HttpRangeByteSource extends RangeByteSource {
  final Uri uri;
  final Map<String, String> headers;
  final HttpClient client;
  final Duration timeout;
  @override
  final int totalLength;

  HttpRangeByteSource._({
    required this.uri,
    required this.headers,
    required this.client,
    required this.timeout,
    required this.totalLength,
  });

  /// 直接复用已确认的总长度构建 Range 读取源，跳过重复 HEAD/0-0 探活
  factory HttpRangeByteSource.withKnownLength({
    required Uri uri,
    required HttpClient client,
    required int totalLength,
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 20),
  }) =>
      HttpRangeByteSource._(
        uri: uri,
        headers: Map<String, String>.from(headers),
        client: client,
        timeout: timeout,
        totalLength: totalLength,
      );

  static final RegExp _contentRangeTotalReg = RegExp(r'^bytes\s+\d+-\d+/(\d+)$', caseSensitive: false);

  static Future<HttpRangeByteSource> open({
    required Uri uri,
    required HttpClient client,
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 15),
  }) async {
    int? resolvedLength;
    bool confirmedRange = false;

    try {
      final headReq = await client.headUrl(uri).timeout(timeout);
      _applyHeaders(headReq, headers);
      final headResp = await headReq.close().timeout(timeout);
      await headResp.drain<void>().catchError((_) {});
      if (headResp.statusCode >= 200 && headResp.statusCode < 400) {
        final acceptRanges = (headResp.headers.value(HttpHeaders.acceptRangesHeader) ?? '').toLowerCase();
        confirmedRange = acceptRanges.contains('bytes');
        if (headResp.contentLength > 0) {
          resolvedLength = headResp.contentLength;
        }
      }
    } catch (_) {}

    // 部分 CDN 对 HEAD 返回 405 或不回传 Accept-Ranges，回退单字节 Range 探测
    if (!confirmedRange || resolvedLength == null || resolvedLength <= 0) {
      final probeReq = await client.getUrl(uri).timeout(timeout);
      _applyHeaders(probeReq, headers);
      probeReq.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
      final probeResp = await probeReq.close().timeout(timeout);
      await probeResp.drain<void>().catchError((_) {});
      if (probeResp.statusCode != HttpStatus.partialContent) {
        throw RangeNotSupportedException('上游返回 HTTP ${probeResp.statusCode}，不支持 Range 随机读取');
      }
      final cr = probeResp.headers.value(HttpHeaders.contentRangeHeader) ?? '';
      final match = _contentRangeTotalReg.firstMatch(cr.trim());
      if (match == null) {
        throw RangeNotSupportedException('上游 206 响应缺少有效总长 Content-Range: $cr');
      }
      resolvedLength = int.parse(match.group(1)!);
    }

    if (resolvedLength <= 0) {
      throw const RangeNotSupportedException('远程资源总长度为 0');
    }

    return HttpRangeByteSource._(
      uri: uri,
      headers: Map<String, String>.from(headers),
      client: client,
      timeout: timeout,
      totalLength: resolvedLength,
    );
  }

  static void _applyHeaders(HttpClientRequest req, Map<String, String> headers) {
    headers.forEach((k, v) {
      if (k.toLowerCase() == 'range' || k.toLowerCase() == 'host') return;
      req.headers.set(k, v);
    });
  }

  @override
  Future<Uint8List> readRange(int start, int endInclusive) async {
    if (start > endInclusive || start < 0 || start >= totalLength) return Uint8List(0);
    final clampedEnd = math.min(endInclusive, totalLength - 1);
    final req = await client.getUrl(uri).timeout(timeout);
    _applyHeaders(req, headers);
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$clampedEnd');
    final resp = await req.close().timeout(timeout);
    if (resp.statusCode != HttpStatus.partialContent && resp.statusCode != HttpStatus.ok) {
      await resp.drain<void>().catchError((_) {});
      throw HttpException('HTTP Range 请求失败: ${resp.statusCode}', uri: uri);
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in resp.timeout(timeout)) {
      builder.add(chunk);
    }
    final bytes = builder.takeBytes();
    if (resp.statusCode == HttpStatus.ok && bytes.length > clampedEnd + 1) {
      return Uint8List.sublistView(bytes, start, clampedEnd + 1);
    }
    return bytes;
  }
}
