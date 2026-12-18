import 'dart:math' as math;
import 'dart:typed_data';
import 'mp4_cenc_sample_index.dart';
import 'range_byte_source.dart';

/// 从 [RangeByteSource] 仅读取顶部盒子头与 `moov`/`moof` 元数据构建 [Mp4CencPlan]
class Mp4CencBoxParser {
  Mp4CencBoxParser._();

  static Future<Mp4CencPlan> parse(RangeByteSource source) async {
    final total = source.totalLength;
    if (total < 16) return Mp4CencPlan(totalLength: total, patches: const [], samples: const []);

    final patches = <CencHeaderPatch>[];
    final samples = <CencSampleEntry>[];
    var defaultIvLen = 8;

    var pos = 0;
    while (pos + 8 <= total) {
      final hdrLen = math.min(16, total - pos);
      final hdrBytes = await source.readRange(pos, pos + hdrLen - 1);
      if (hdrBytes.length < 8) break;
      var sz = _u32(hdrBytes, 0);
      final ty = _fourCc(hdrBytes, 4);
      var boxHdr = 8;
      if (sz == 1 && hdrBytes.length >= 16) {
        sz = _u64(hdrBytes, 8);
        boxHdr = 16;
      } else if (sz == 0) {
        sz = total - pos;
      }
      if (sz < boxHdr || pos + sz > total) break;

      if (ty == 'moov' && sz <= 32 * 1024 * 1024) {
        final moovBytes = await source.readRange(pos, pos + sz - 1);
        _parseMoov(moovBytes, pos, patches, samples, (v) => defaultIvLen = v);
      } else if (ty == 'moof' && sz <= 8 * 1024 * 1024) {
        final moofBytes = await source.readRange(pos, pos + sz - 1);
        _parseMoof(moofBytes, pos, defaultIvLen, patches, samples);
      }
      pos += sz;
    }

    return Mp4CencPlan(totalLength: total, patches: patches, samples: samples);
  }

  static void _parseMoov(
    Uint8List b,
    int baseOffset,
    List<CencHeaderPatch> patches,
    List<CencSampleEntry> samples,
    void Function(int) onDefaultIvLen,
  ) {
    _walkBoxes(b, 8, b.length, (ty, pos, sz, _) {
      if (ty != 'trak') return;
      var ivLen = 8;
      int? sencLocalPos;
      var sencLocalEnd = 0;
      final sampleSizes = <int>[];
      final stsc = <({int firstChunk, int samplesPerChunk})>[];
      final chunkOffsets = <int>[];

      void walk(int s, int e) {
        _walkBoxes(b, s, e, (cTy, cPos, cSz, cHdr) {
          if (cTy == 'mdia' || cTy == 'minf' || cTy == 'stbl' || cTy == 'sinf' || cTy == 'schi') {
            walk(cPos + cHdr, cPos + cSz);
          } else if (cTy == 'stsd' && cPos + cHdr + 8 <= cPos + cSz) {
            walk(cPos + cHdr + 8, cPos + cSz);
          } else if ((cTy == 'encv' || cTy == 'enca') && cPos + cHdr + 8 < cPos + cSz) {
            final skip = cTy == 'encv' ? 78 : 28;
            if (cPos + cHdr + skip < cPos + cSz) {
              _walkBoxes(b, cPos + cHdr + skip, cPos + cSz, (sTy, sPos, sSz, sHdr) {
                if (sTy == 'sinf') {
                  patches.add(CencHeaderPatch(baseOffset + sPos + 4, _asciiBytes('free')));
                  walk(sPos + sHdr, sPos + sSz);
                  _walkBoxes(b, sPos + sHdr, sPos + sSz, (fTy, fPos, fSz, fHdr) {
                    if (fTy == 'frma' && fPos + fHdr + 4 <= fPos + fSz) {
                      patches.add(CencHeaderPatch(
                        baseOffset + cPos + 4,
                        Uint8List.fromList(b.sublist(fPos + fHdr, fPos + fHdr + 4)),
                      ));
                    }
                  });
                }
              });
            }
          } else if (cTy == 'tenc' && cPos + cHdr + 8 <= cPos + cSz) {
            final v = b[cPos + cHdr + 7];
            if (v == 8 || v == 16) {
              ivLen = v;
              onDefaultIvLen(v);
            }
          } else if (cTy == 'senc') {
            sencLocalPos = cPos;
            sencLocalEnd = cPos + cSz;
            patches.add(CencHeaderPatch(baseOffset + cPos + 4, _asciiBytes('free')));
          } else if (cTy == 'stsz' && cPos + cHdr + 12 <= cPos + cSz) {
            final fixed = _u32(b, cPos + cHdr + 4);
            final count = _u32(b, cPos + cHdr + 8);
            if (fixed > 0) {
              for (var i = 0; i < count; i++) {
                sampleSizes.add(fixed);
              }
            } else {
              for (var i = 0, p = cPos + cHdr + 12; i < count && p + 4 <= cPos + cSz; i++, p += 4) {
                sampleSizes.add(_u32(b, p));
              }
            }
          } else if (cTy == 'stsc' && cPos + cHdr + 8 <= cPos + cSz) {
            final count = _u32(b, cPos + cHdr + 4);
            for (var i = 0, p = cPos + cHdr + 8; i < count && p + 12 <= cPos + cSz; i++, p += 12) {
              stsc.add((firstChunk: _u32(b, p), samplesPerChunk: _u32(b, p + 4)));
            }
          } else if (cTy == 'stco' && cPos + cHdr + 8 <= cPos + cSz) {
            final count = _u32(b, cPos + cHdr + 4);
            for (var i = 0, p = cPos + cHdr + 8; i < count && p + 4 <= cPos + cSz; i++, p += 4) {
              chunkOffsets.add(_u32(b, p));
            }
          } else if (cTy == 'co64' && cPos + cHdr + 8 <= cPos + cSz) {
            final count = _u32(b, cPos + cHdr + 4);
            for (var i = 0, p = cPos + cHdr + 8; i < count && p + 8 <= cPos + cSz; i++, p += 8) {
              chunkOffsets.add(_u64(b, p));
            }
          }
        });
      }

      walk(pos + 8, pos + sz);
      if (sencLocalPos == null || sampleSizes.isEmpty || stsc.isEmpty || chunkOffsets.isEmpty) return;

      final locs = _buildNonFragmentedLocs(sampleSizes, stsc, chunkOffsets);
      _extractSencEntries(b, sencLocalPos!, sencLocalEnd, ivLen, locs, samples);
    });
  }

  static void _parseMoof(
    Uint8List b,
    int moofFileOffset,
    int defaultIvLen,
    List<CencHeaderPatch> patches,
    List<CencSampleEntry> samples,
  ) {
    _walkBoxes(b, 8, b.length, (ty, pos, sz, hdr) {
      if (ty != 'traf') return;
      var baseDataOffset = moofFileOffset;
      var defaultSampleSize = 0;
      int? dataOffset;
      final sampleSizes = <int>[];
      int? sencLocalPos;
      var sencLocalEnd = 0;

      _walkBoxes(b, pos + hdr, pos + sz, (cTy, cPos, cSz, cHdr) {
        if (cTy == 'tfhd' && cPos + cHdr + 4 <= cPos + cSz) {
          final flags = _u32(b, cPos + cHdr) & 0xFFFFFF;
          var p = cPos + cHdr + 8;
          if ((flags & 0x01) != 0 && p + 8 <= cPos + cSz) {
            baseDataOffset = _u64(b, p);
            p += 8;
          }
          if ((flags & 0x02) != 0) p += 4;
          if ((flags & 0x08) != 0) p += 4;
          if ((flags & 0x10) != 0 && p + 4 <= cPos + cSz) {
            defaultSampleSize = _u32(b, p);
          }
        } else if (cTy == 'trun' && cPos + cHdr + 8 <= cPos + cSz) {
          final flags = _u32(b, cPos + cHdr) & 0xFFFFFF;
          final count = _u32(b, cPos + cHdr + 4);
          var p = cPos + cHdr + 8;
          if ((flags & 0x01) != 0 && p + 4 <= cPos + cSz) {
            dataOffset = _i32(b, p);
            p += 4;
          }
          if ((flags & 0x04) != 0) p += 4;
          for (var i = 0; i < count && p <= cPos + cSz; i++) {
            if ((flags & 0x100) != 0) p += 4;
            var sSize = defaultSampleSize;
            if ((flags & 0x200) != 0 && p + 4 <= cPos + cSz) {
              sSize = _u32(b, p);
              p += 4;
            }
            sampleSizes.add(sSize);
            if ((flags & 0x400) != 0) p += 4;
            if ((flags & 0x800) != 0) p += 4;
          }
        } else if (cTy == 'senc') {
          sencLocalPos = cPos;
          sencLocalEnd = cPos + cSz;
          patches.add(CencHeaderPatch(moofFileOffset + cPos + 4, _asciiBytes('free')));
        }
      });

      if (sencLocalPos == null || dataOffset == null || sampleSizes.isEmpty) return;
      var cur = baseDataOffset + dataOffset!;
      final locs = <({int offset, int size})>[];
      for (final s in sampleSizes) {
        locs.add((offset: cur, size: s));
        cur += s;
      }
      _extractSencEntries(b, sencLocalPos!, sencLocalEnd, defaultIvLen, locs, samples);
    });
  }

  static List<({int offset, int size})> _buildNonFragmentedLocs(
    List<int> sampleSizes,
    List<({int firstChunk, int samplesPerChunk})> stsc,
    List<int> chunkOffsets,
  ) {
    final out = <({int offset, int size})>[];
    var sampleIdx = 0;
    for (var chunkIdx = 0; chunkIdx < chunkOffsets.length && sampleIdx < sampleSizes.length; chunkIdx++) {
      final chunkNum = chunkIdx + 1;
      var spc = stsc.first.samplesPerChunk;
      for (var e = stsc.length - 1; e >= 0; e--) {
        if (chunkNum >= stsc[e].firstChunk) {
          spc = stsc[e].samplesPerChunk;
          break;
        }
      }
      var cur = chunkOffsets[chunkIdx];
      for (var k = 0; k < spc && sampleIdx < sampleSizes.length; k++) {
        final sz = sampleSizes[sampleIdx++];
        out.add((offset: cur, size: sz));
        cur += sz;
      }
    }
    return out;
  }

  static void _extractSencEntries(
    Uint8List b,
    int sencPos,
    int sencEnd,
    int ivLen,
    List<({int offset, int size})> locs,
    List<CencSampleEntry> out,
  ) {
    if (sencPos + 16 > sencEnd || locs.isEmpty) return;
    final flags = _u32(b, sencPos + 8) & 0xFFFFFF;
    final hasSubs = (flags & 0x02) != 0;
    final count = math.min(_u32(b, sencPos + 12), locs.length);
    var sp = sencPos + 16;

    for (var i = 0; i < count; i++) {
      if (sp + ivLen > sencEnd) break;
      final iv16 = Uint8List(16);
      for (var j = 0; j < ivLen; j++) {
        iv16[j] = b[sp + j];
      }
      sp += ivLen;
      List<({int clearBytes, int encBytes})>? subs;
      if (hasSubs && sp + 2 <= sencEnd) {
        final subCount = _u16(b, sp);
        sp += 2;
        subs = [];
        for (var si = 0; si < subCount && sp + 6 <= sencEnd; si++) {
          subs.add((clearBytes: _u16(b, sp), encBytes: _u32(b, sp + 2)));
          sp += 6;
        }
      }
      final loc = locs[i];
      out.add(CencSampleEntry(offset: loc.offset, size: loc.size, iv16: iv16, subsamples: subs));
    }
  }

  static int _u16(Uint8List b, int p) => (b[p] << 8) | b[p + 1];
  static int _u32(Uint8List b, int p) => (b[p] << 24) | (b[p + 1] << 16) | (b[p + 2] << 8) | b[p + 3];
  static int _i32(Uint8List b, int p) => _u32(b, p).toSigned(32);
  static int _u64(Uint8List b, int p) => _u32(b, p) * 4294967296 + _u32(b, p + 4);
  static String _fourCc(Uint8List b, int p) => String.fromCharCodes([b[p], b[p + 1], b[p + 2], b[p + 3]]);
  static Uint8List _asciiBytes(String s) => Uint8List.fromList(s.codeUnits);

  static void _walkBoxes(Uint8List b, int start, int end, void Function(String, int, int, int) visit) {
    var pos = start;
    while (pos + 8 <= end) {
      var sz = _u32(b, pos);
      final ty = _fourCc(b, pos + 4);
      var hdr = 8;
      if (sz == 1 && pos + 16 <= end) {
        sz = _u64(b, pos + 8);
        hdr = 16;
      } else if (sz == 0) {
        sz = end - pos;
      }
      if (sz < 8 || pos + sz > end) break;
      visit(ty, pos, sz, hdr);
      pos += sz;
    }
  }
}
