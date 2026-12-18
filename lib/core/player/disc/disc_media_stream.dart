import 'dart:math' as math;
import 'dart:typed_data';
import '../streaming/virtual_media_stream.dart';
import 'disc_models.dart';

/// 将多段 `.m2ts`（192B→188B TS 剥头）或 `.vob` 无缝拼接为支持任意 `Range` 拖动的 [VirtualMediaStream]
class DiscTitleMediaStream extends VirtualMediaStream {
  final DiscTitle title;
  final int streamChunkBytes;
  late final List<({int logicalStart, int logicalEnd, DiscClipRange clip})> _spans;
  @override
  late final int totalLength;

  DiscTitleMediaStream(this.title, {this.streamChunkBytes = 256 * 1024}) {
    final list = <({int logicalStart, int logicalEnd, DiscClipRange clip})>[];
    var cur = 0;
    for (final c in title.clips) {
      final len = c.logicalLength;
      if (len <= 0) continue;
      list.add((logicalStart: cur, logicalEnd: cur + len - 1, clip: c));
      cur += len;
    }
    _spans = list;
    totalLength = cur;
  }

  @override
  String get contentType => 'video/mp2t';

  @override
  Stream<Uint8List> openRange(
    int start,
    int endInclusive, {
    bool Function()? isCancelled,
  }) async* {
    if (totalLength <= 0 || start > endInclusive || start < 0 || start >= totalLength) return;
    final limit = math.min(endInclusive, totalLength - 1);
    var cursor = start;

    for (final span in _spans) {
      if (cursor > limit) break;
      if (span.logicalEnd < cursor) continue;
      final segStart = math.max(cursor, span.logicalStart) - span.logicalStart;
      final segEnd = math.min(limit, span.logicalEnd) - span.logicalStart;
      if (segStart > segEnd) continue;

      if (!span.clip.isM2ts192) {
        yield* _streamRawClip(span.clip, segStart, segEnd, isCancelled);
      } else {
        yield* _streamM2tsAsTs188(span.clip, segStart, segEnd, isCancelled);
      }
      cursor = span.logicalStart + segEnd + 1;
    }
  }

  Stream<Uint8List> _streamRawClip(
    DiscClipRange clip,
    int relStart,
    int relEnd,
    bool Function()? isCancelled,
  ) async* {
    var pos = relStart;
    while (pos <= relEnd) {
      if (isCancelled != null && isCancelled()) break;
      final end = math.min(relEnd, pos + streamChunkBytes - 1);
      final bytes = await clip.source.readRange(clip.sourceOffset + pos, clip.sourceOffset + end);
      if (bytes.isEmpty) break;
      yield bytes;
      pos += bytes.length;
    }
  }

  Stream<Uint8List> _streamM2tsAsTs188(
    DiscClipRange clip,
    int relStart,
    int relEnd,
    bool Function()? isCancelled,
  ) async* {
    final packetsPerWindow = math.max(1, streamChunkBytes ~/ 188);
    var pktIdx = relStart ~/ 188;
    final lastPkt = relEnd ~/ 188;

    while (pktIdx <= lastPkt) {
      if (isCancelled != null && isCancelled()) break;
      final batchEndPkt = math.min(lastPkt, pktIdx + packetsPerWindow - 1);
      final rawStart = clip.sourceOffset + pktIdx * 192;
      final rawEnd = clip.sourceOffset + (batchEndPkt + 1) * 192 - 1;
      final raw = await clip.source.readRange(rawStart, rawEnd);
      if (raw.length < 192) break;

      final availPkts = raw.length ~/ 192;
      final out = BytesBuilder(copy: false);
      for (var i = 0; i < availPkts; i++) {
        final curPkt = pktIdx + i;
        final pktLogicalStart = curPkt * 188;
        final sliceFrom = math.max(0, relStart - pktLogicalStart);
        final sliceTo = math.min(188, relEnd - pktLogicalStart + 1);
        if (sliceFrom < sliceTo) {
          final tsBase = i * 192 + 4; // 剥离 4 字节 TP_extra_header
          out.add(Uint8List.sublistView(raw, tsBase + sliceFrom, tsBase + sliceTo));
        }
      }
      final chunk = out.takeBytes();
      if (chunk.isNotEmpty) yield chunk;
      pktIdx += availPkts;
    }
  }
}
