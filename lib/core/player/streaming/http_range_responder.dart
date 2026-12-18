import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'virtual_media_stream.dart';

/// 通用 HTTP Range 媒体流响应器（统一承载 `HEAD` / `200` / `206` / 后缀范围 / `416` / 背压与断连取消）
class HttpRangeResponder {
  HttpRangeResponder._();

  static ({int? start, int? end, bool invalid}) parseRangeHeader(String? rawHeader, int totalLength) {
    if (rawHeader == null || rawHeader.trim().isEmpty) {
      return (start: 0, end: totalLength > 0 ? totalLength - 1 : -1, invalid: false);
    }
    final trimmed = rawHeader.trim();
    if (!trimmed.toLowerCase().startsWith('bytes=')) {
      return (start: null, end: null, invalid: true);
    }
    if (totalLength <= 0) {
      return (start: null, end: null, invalid: true);
    }
    final spec = trimmed.substring(6).split(',').first.trim();
    final parts = spec.split('-');
    if (parts.length != 2) {
      return (start: null, end: null, invalid: true);
    }

    int? start;
    int? end;
    if (parts[0].trim().isEmpty) {
      final suffix = int.tryParse(parts[1].trim());
      if (suffix != null && suffix > 0) {
        start = math.max(0, totalLength - suffix);
        end = totalLength - 1;
      }
    } else {
      final parsedStart = int.tryParse(parts[0].trim());
      final endRaw = parts[1].trim().isNotEmpty ? int.tryParse(parts[1].trim()) : null;
      if (parsedStart != null && (parts[1].trim().isEmpty || (endRaw != null && endRaw >= parsedStart))) {
        start = parsedStart;
        end = (endRaw ?? (totalLength - 1)).clamp(0, totalLength - 1);
      }
    }

    if (start == null || end == null || start < 0 || start >= totalLength || start > end) {
      return (start: null, end: null, invalid: true);
    }
    return (start: start, end: end, invalid: false);
  }

  static Future<void> serve(HttpRequest request, VirtualMediaStream stream) async {
    final total = stream.totalLength;
    final resp = request.response;
    resp.headers.set('Access-Control-Allow-Origin', '*');
    resp.headers.set('Access-Control-Allow-Headers', '*');
    resp.headers.set(HttpHeaders.acceptRangesHeader, stream.supportsRanges ? 'bytes' : 'none');
    resp.headers.set(HttpHeaders.contentTypeHeader, stream.contentType);

    if (request.method.toUpperCase() == 'HEAD') {
      resp.statusCode = HttpStatus.ok;
      if (total >= 0) resp.contentLength = total;
      await resp.close();
      return;
    }

    final rawRange = request.headers.value(HttpHeaders.rangeHeader);
    final hasRangeHeader = rawRange != null && rawRange.trim().isNotEmpty;

    if (hasRangeHeader && stream.supportsRanges) {
      final parsed = parseRangeHeader(rawRange, total);
      if (parsed.invalid || parsed.start == null || parsed.end == null) {
        resp.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        resp.headers.set(HttpHeaders.contentRangeHeader, 'bytes */${math.max(0, total)}');
        await resp.close();
        return;
      }
      final start = parsed.start!;
      final end = parsed.end!;
      resp.statusCode = HttpStatus.partialContent;
      resp.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$total');
      resp.contentLength = end - start + 1;
      await _pipeStream(resp, stream, start, end);
      return;
    }

    if (total <= 0) {
      resp.statusCode = HttpStatus.ok;
      resp.contentLength = 0;
      await resp.close();
      return;
    }

    resp.statusCode = HttpStatus.ok;
    resp.contentLength = total;
    await _pipeStream(resp, stream, 0, total - 1);
  }

  static Future<void> _pipeStream(
    HttpResponse response,
    VirtualMediaStream stream,
    int start,
    int end,
  ) async {
    var closed = false;
    unawaited(response.done.then((_) => closed = true, onError: (_) => closed = true));
    response.bufferOutput = false;
    try {
      await for (final chunk in stream.openRange(start, end, isCancelled: () => closed)) {
        if (closed) break;
        if (chunk.isEmpty) continue;
        response.add(chunk);
        await response.flush();
      }
    } catch (_) {
      // 客户端提前关闭连接或流中断时静默收尾
    } finally {
      try {
        await response.close();
      } catch (_) {}
    }
  }
}
