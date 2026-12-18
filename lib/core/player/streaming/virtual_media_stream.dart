import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'range_byte_source.dart';

/// 协议无关的虚拟可拖动媒体流抽象（由 CENC 解密流、ISO/BDMV 盘片流等共同实现）
abstract class VirtualMediaStream {
  String get contentType;
  int get totalLength;
  bool get supportsRanges => true;

  /// 流式读取闭区间 `[start, endInclusive]` 的媒体字节
  Stream<Uint8List> openRange(
    int start,
    int endInclusive, {
    bool Function()? isCancelled,
  });

  Future<void> close() async {}
}

/// 将任意 [RangeByteSource] 直接适配为按固定步长吐块的 [VirtualMediaStream]
class ByteSourceMediaStream extends VirtualMediaStream {
  final RangeByteSource source;
  @override
  final String contentType;
  final int streamChunkBytes;

  ByteSourceMediaStream({
    required this.source,
    this.contentType = 'application/octet-stream',
    this.streamChunkBytes = 256 * 1024,
  });

  @override
  int get totalLength => source.totalLength;

  @override
  Stream<Uint8List> openRange(
    int start,
    int endInclusive, {
    bool Function()? isCancelled,
  }) async* {
    if (totalLength <= 0 || start > endInclusive || start < 0 || start >= totalLength) return;
    final limit = math.min(endInclusive, totalLength - 1);
    var cursor = start;
    while (cursor <= limit) {
      if (isCancelled != null && isCancelled()) break;
      final end = math.min(limit, cursor + streamChunkBytes - 1);
      final chunk = await source.readRange(cursor, end);
      if (chunk.isEmpty) break;
      yield chunk;
      cursor += chunk.length;
    }
  }

  @override
  Future<void> close() => source.close();
}
