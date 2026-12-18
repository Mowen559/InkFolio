import 'dart:math' as math;
import 'dart:typed_data';
import 'package:pointycastle/export.dart';
import 'mp4_cenc_box_parser.dart';
import 'range_byte_source.dart';

/// 单个 MP4 样本在原文件中的加密定位元数据
class CencSampleEntry {
  final int offset;
  final int size;
  final Uint8List iv16;
  final List<({int clearBytes, int encBytes})>? subsamples;

  const CencSampleEntry({
    required this.offset,
    required this.size,
    required this.iv16,
    this.subsamples,
  });

  int get endExclusive => offset + size;
}

/// 流式输出时需要原位改写的容器头部字节补丁（如 `encv->hev1`、`sinf->free`、`senc->free`）
class CencHeaderPatch {
  final int offset;
  final Uint8List bytes;
  const CencHeaderPatch(this.offset, this.bytes);
}

/// 纯元信息 MP4 CENC 索引计划（内存仅保留盒改写补丁与样本定位表，不持有媒体荷载）
class Mp4CencPlan {
  final int totalLength;
  final List<CencHeaderPatch> patches;
  final List<CencSampleEntry> samples;

  Mp4CencPlan({
    required this.totalLength,
    required List<CencHeaderPatch> patches,
    required List<CencSampleEntry> samples,
  })  : patches = List.unmodifiable(patches..sort((a, b) => a.offset.compareTo(b.offset))),
        samples = List.unmodifiable(samples..sort((a, b) => a.offset.compareTo(b.offset)));

  static Future<Mp4CencPlan> buildFromByteSource(RangeByteSource source) => Mp4CencBoxParser.parse(source);

  /// 对从 [RangeByteSource] 拉取的任意窗口 `[windowStart, windowStart + windowBytes.length)`
  /// 就地应用容器标记补丁与 AES-128-CTR 精确偏移解密
  void decryptWindowInPlace(Uint8List windowBytes, int windowStart, Uint8List key) {
    if (windowBytes.isEmpty) return;
    final windowEnd = windowStart + windowBytes.length;

    for (final p in patches) {
      final pEnd = p.offset + p.bytes.length;
      if (pEnd <= windowStart || p.offset >= windowEnd) continue;
      final ovStart = math.max(windowStart, p.offset);
      final ovEnd = math.min(windowEnd, pEnd);
      for (var pos = ovStart; pos < ovEnd; pos++) {
        windowBytes[pos - windowStart] = p.bytes[pos - p.offset];
      }
    }

    if (samples.isEmpty || key.length != 16) return;
    var idx = _lowerBoundSample(windowStart);
    final aes = AESEngine()..init(true, KeyParameter(key));

    for (; idx < samples.length; idx++) {
      final s = samples[idx];
      if (s.offset >= windowEnd) break;
      if (s.size <= 0 || s.endExclusive <= windowStart) continue;
      _decryptSampleOverlap(aes, s, windowBytes, windowStart, windowEnd);
    }
  }

  int _lowerBoundSample(int targetOffset) {
    var lo = 0;
    var hi = samples.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (samples[mid].endExclusive <= targetOffset) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  static void _decryptSampleOverlap(
    AESEngine aes,
    CencSampleEntry sample,
    Uint8List buf,
    int winStart,
    int winEnd,
  ) {
    final subs = sample.subsamples;
    if (subs == null || subs.isEmpty) {
      final ovStart = math.max(winStart, sample.offset);
      final ovEnd = math.min(winEnd, sample.endExclusive);
      if (ovStart < ovEnd) {
        _xorAesCtrSlice(
          aes: aes,
          baseIv16: sample.iv16,
          cipherOffsetInSample: ovStart - sample.offset,
          buf: buf,
          bufOffset: ovStart - winStart,
          length: ovEnd - ovStart,
        );
      }
      return;
    }

    var fileCur = sample.offset;
    var cipherPos = 0;
    for (final sub in subs) {
      fileCur += sub.clearBytes;
      final encStart = fileCur;
      final encEnd = math.min(sample.endExclusive, encStart + sub.encBytes);
      if (encEnd > encStart) {
        final ovStart = math.max(winStart, encStart);
        final ovEnd = math.min(winEnd, encEnd);
        if (ovStart < ovEnd) {
          _xorAesCtrSlice(
            aes: aes,
            baseIv16: sample.iv16,
            cipherOffsetInSample: cipherPos + (ovStart - encStart),
            buf: buf,
            bufOffset: ovStart - winStart,
            length: ovEnd - ovStart,
          );
        }
        cipherPos += encEnd - encStart;
      }
      fileCur = encEnd;
      if (fileCur >= winEnd || fileCur >= sample.endExclusive) break;
    }
  }

  /// 直接按密文偏移定位 AES-128-CTR 块计数器，支持跨样本边界的任意字节 Range 解密
  static void _xorAesCtrSlice({
    required AESEngine aes,
    required Uint8List baseIv16,
    required int cipherOffsetInSample,
    required Uint8List buf,
    required int bufOffset,
    required int length,
  }) {
    final counter = Uint8List(16);
    final keystream = Uint8List(16);
    var blockIdx = cipherOffsetInSample >> 4;
    var byteInBlock = cipherOffsetInSample & 0x0F;
    var remaining = length;
    var outPos = bufOffset;

    while (remaining > 0) {
      _addCounter(baseIv16, blockIdx, counter);
      aes.processBlock(counter, 0, keystream, 0);
      final take = math.min(remaining, 16 - byteInBlock);
      for (var i = 0; i < take; i++) {
        buf[outPos + i] ^= keystream[byteInBlock + i];
      }
      outPos += take;
      remaining -= take;
      blockIdx++;
      byteInBlock = 0;
    }
  }

  static void _addCounter(Uint8List baseIv16, int add, Uint8List out) {
    out.setAll(0, baseIv16);
    var carry = add;
    for (var i = 15; i >= 0 && carry > 0; i--) {
      final sum = out[i] + (carry & 0xFF);
      out[i] = sum & 0xFF;
      carry = (carry >> 8) + (sum >> 8);
    }
  }
}
