import 'dart:typed_data';
import 'package:pointycastle/export.dart';

/// 纯 Dart MP4 CENC (AES-128-CTR) 流解密器
///
/// 同时支持标准非分片 MP4 (`moov/trak/mdia/minf/stbl` 含 `senc`+`stsz`+`stsc`+`stco`)
/// 与分片 fMP4 (`moof/traf` 含 `senc`+`tfhd`+`trun`)。
class Mp4CencDecryptor {
  Mp4CencDecryptor._();

  static int _u16(Uint8List b, int p) => (b[p] << 8) | b[p + 1];
  static int _u32(Uint8List b, int p) =>
      (b[p] << 24) | (b[p + 1] << 16) | (b[p + 2] << 8) | b[p + 3];
  static int _i32(Uint8List b, int p) => _u32(b, p).toSigned(32);
  static int _u64(Uint8List b, int p) => _u32(b, p) * 4294967296 + _u32(b, p + 4);
  static String _fourCc(Uint8List b, int p) =>
      String.fromCharCodes([b[p], b[p + 1], b[p + 2], b[p + 3]]);

  static void _putFourCc(Uint8List b, int p, String s) {
    for (var i = 0; i < 4; i++) {
      b[p + i] = s.codeUnitAt(i) & 0xFF;
    }
  }

  static void _walkBoxes(
    Uint8List b,
    int start,
    int end,
    void Function(String type, int pos, int size, int hdr) visit,
  ) {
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

  static Uint8List hexToBytes(String hex) {
    final clean = hex.replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
    final out = Uint8List(clean.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static void _decryptSencSamples({
    required Uint8List data,
    required CTRStreamCipher cipher,
    required Uint8List key,
    required int sencPos,
    required int sencEnd,
    required int defaultIvLen,
    required List<({int offset, int size})> samples,
  }) {
    if (sencPos + 16 > sencEnd || samples.isEmpty) return;
    final sFlags = _u32(data, sencPos + 8) & 0xFFFFFF;
    final hasSubsamples = (sFlags & 0x02) != 0;
    final sampleCount = _u32(data, sencPos + 12);
    var sp = sencPos + 16;
    final total = sampleCount < samples.length ? sampleCount : samples.length;

    for (var i = 0; i < total; i++) {
      final sample = samples[i];
      if (sp + defaultIvLen > sencEnd || sample.offset + sample.size > data.length) break;
      final iv16 = Uint8List(16);
      for (var j = 0; j < defaultIvLen; j++) {
        iv16[j] = data[sp + j];
      }
      sp += defaultIvLen;
      cipher.init(false, ParametersWithIV(KeyParameter(key), iv16));

      if (hasSubsamples && sp + 2 <= sencEnd) {
        final subCount = _u16(data, sp);
        sp += 2;
        var cur = sample.offset;
        for (var si = 0; si < subCount && sp + 6 <= sencEnd; si++) {
          final clearBytes = _u16(data, sp);
          final encBytes = _u32(data, sp + 2);
          sp += 6;
          cur += clearBytes;
          if (encBytes > 0 && cur + encBytes <= sample.offset + sample.size) {
            final slice = Uint8List.sublistView(data, cur, cur + encBytes);
            cipher.processBytes(slice, 0, encBytes, slice, 0);
            cur += encBytes;
          }
        }
      } else if (sample.size > 0) {
        final slice = Uint8List.sublistView(data, sample.offset, sample.offset + sample.size);
        cipher.processBytes(slice, 0, sample.size, slice, 0);
      }
    }
    _putFourCc(data, sencPos + 4, 'free');
  }

  static List<({int offset, int size})> _buildNonFragmentedSamples(
    Uint8List b, {
    required List<int> sampleSizes,
    required List<({int firstChunk, int samplesPerChunk})> stscEntries,
    required List<int> chunkOffsets,
  }) {
    if (sampleSizes.isEmpty || stscEntries.isEmpty || chunkOffsets.isEmpty) return const [];
    final out = <({int offset, int size})>[];
    var sampleIdx = 0;
    for (var chunkIdx = 0; chunkIdx < chunkOffsets.length && sampleIdx < sampleSizes.length; chunkIdx++) {
      final chunkNum = chunkIdx + 1;
      var spc = stscEntries.first.samplesPerChunk;
      for (var e = stscEntries.length - 1; e >= 0; e--) {
        if (chunkNum >= stscEntries[e].firstChunk) {
          spc = stscEntries[e].samplesPerChunk;
          break;
        }
      }
      var curOffset = chunkOffsets[chunkIdx];
      for (var k = 0; k < spc && sampleIdx < sampleSizes.length; k++) {
        final sz = sampleSizes[sampleIdx++];
        out.add((offset: curOffset, size: sz));
        curOffset += sz;
      }
    }
    return out;
  }

  static int _processMoovTrak(
    Uint8List data,
    int trakPos,
    int trakEnd,
    CTRStreamCipher cipher,
    Uint8List key,
  ) {
    var ivLen = 8;
    int? sencPos;
    var sencEnd = 0;
    final sampleSizes = <int>[];
    final stscEntries = <({int firstChunk, int samplesPerChunk})>[];
    final chunkOffsets = <int>[];

    void walk(int s, int e) {
      _walkBoxes(data, s, e, (ty, pos, sz, hdr) {
        if (ty == 'mdia' || ty == 'minf' || ty == 'stbl' || ty == 'sinf' || ty == 'schi') {
          walk(pos + hdr, pos + sz);
        } else if (ty == 'stsd' && pos + hdr + 8 <= pos + sz) {
          walk(pos + hdr + 8, pos + sz);
        } else if ((ty == 'encv' || ty == 'enca') && pos + hdr + 8 < pos + sz) {
          final entrySkip = ty == 'encv' ? 78 : 28;
          String? origFormat;
          int? sinfPos;
          if (pos + hdr + entrySkip < pos + sz) {
            _walkBoxes(data, pos + hdr + entrySkip, pos + sz, (cTy, cPos, cSz, cHdr) {
              if (cTy == 'sinf') {
                sinfPos = cPos;
                walk(cPos + cHdr, cPos + cSz);
                _walkBoxes(data, cPos + cHdr, cPos + cSz, (sTy, sPos, sSz, sHdr) {
                  if (sTy == 'frma' && sPos + sHdr + 4 <= sPos + sSz) {
                    origFormat = _fourCc(data, sPos + sHdr);
                  }
                });
              }
            });
          }
          if (origFormat != null) _putFourCc(data, pos + 4, origFormat!);
          if (sinfPos != null) _putFourCc(data, sinfPos! + 4, 'free');
        } else if (ty == 'tenc' && pos + hdr + 8 <= pos + sz) {
          final v = data[pos + hdr + 7];
          if (v == 8 || v == 16) ivLen = v;
        } else if (ty == 'senc') {
          sencPos = pos;
          sencEnd = pos + sz;
        } else if (ty == 'stsz' && pos + hdr + 12 <= pos + sz) {
          final fixedSize = _u32(data, pos + hdr + 4);
          final count = _u32(data, pos + hdr + 8);
          if (fixedSize > 0) {
            for (var i = 0; i < count; i++) {
              sampleSizes.add(fixedSize);
            }
          } else {
            var p = pos + hdr + 12;
            for (var i = 0; i < count && p + 4 <= pos + sz; i++, p += 4) {
              sampleSizes.add(_u32(data, p));
            }
          }
        } else if (ty == 'stsc' && pos + hdr + 8 <= pos + sz) {
          final count = _u32(data, pos + hdr + 4);
          var p = pos + hdr + 8;
          for (var i = 0; i < count && p + 12 <= pos + sz; i++, p += 12) {
            stscEntries.add((firstChunk: _u32(data, p), samplesPerChunk: _u32(data, p + 4)));
          }
        } else if (ty == 'stco' && pos + hdr + 8 <= pos + sz) {
          final count = _u32(data, pos + hdr + 4);
          var p = pos + hdr + 8;
          for (var i = 0; i < count && p + 4 <= pos + sz; i++, p += 4) {
            chunkOffsets.add(_u32(data, p));
          }
        } else if (ty == 'co64' && pos + hdr + 8 <= pos + sz) {
          final count = _u32(data, pos + hdr + 4);
          var p = pos + hdr + 8;
          for (var i = 0; i < count && p + 8 <= pos + sz; i++, p += 8) {
            chunkOffsets.add(_u64(data, p));
          }
        }
      });
    }

    walk(trakPos + 8, trakEnd);
    if (sencPos != null) {
      final samples = _buildNonFragmentedSamples(
        data,
        sampleSizes: sampleSizes,
        stscEntries: stscEntries,
        chunkOffsets: chunkOffsets,
      );
      _decryptSencSamples(
        data: data,
        cipher: cipher,
        key: key,
        sencPos: sencPos!,
        sencEnd: sencEnd,
        defaultIvLen: ivLen,
        samples: samples,
      );
    }
    return ivLen;
  }

  /// 就地解密 MP4 字节并返回明文 MP4 字节（失败或非加密时安全回落原字节）
  static Uint8List decryptInPlace(Uint8List data, String keyHex) {
    final key = hexToBytes(keyHex);
    if (key.length != 16 || data.length < 16) return data;

    var defaultIvLen = 8;
    final moofs = <({int pos, int end})>[];
    final cipher = CTRStreamCipher(AESEngine());

    _walkBoxes(data, 0, data.length, (ty, pos, sz, _) {
      if (ty == 'moov') {
        _walkBoxes(data, pos + 8, pos + sz, (mTy, mPos, mSz, _) {
          if (mTy == 'trak') {
            defaultIvLen = _processMoovTrak(data, mPos, mPos + mSz, cipher, key);
          }
        });
      } else if (ty == 'moof') {
        moofs.add((pos: pos, end: pos + sz));
      }
    });

    for (final moof in moofs) {
      _walkBoxes(data, moof.pos + 8, moof.end, (ty, pos, sz, hdr) {
        if (ty != 'traf') return;
        int baseDataOffset = moof.pos;
        int defaultSampleSize = 0;
        int? dataOffset;
        final sampleSizes = <int>[];
        int? sencPos;
        int sencEnd = 0;

        _walkBoxes(data, pos + hdr, pos + sz, (cTy, cPos, cSz, cHdr) {
          if (cTy == 'tfhd' && cPos + cHdr + 4 <= cPos + cSz) {
            final flags = _u32(data, cPos + cHdr) & 0xFFFFFF;
            var p = cPos + cHdr + 8;
            if ((flags & 0x01) != 0 && p + 8 <= cPos + cSz) {
              baseDataOffset = _u64(data, p);
              p += 8;
            }
            if ((flags & 0x02) != 0) p += 4;
            if ((flags & 0x08) != 0) p += 4;
            if ((flags & 0x10) != 0 && p + 4 <= cPos + cSz) {
              defaultSampleSize = _u32(data, p);
            }
          } else if (cTy == 'trun' && cPos + cHdr + 8 <= cPos + cSz) {
            final flags = _u32(data, cPos + cHdr) & 0xFFFFFF;
            final count = _u32(data, cPos + cHdr + 4);
            var p = cPos + cHdr + 8;
            if ((flags & 0x01) != 0 && p + 4 <= cPos + cSz) {
              dataOffset = _i32(data, p);
              p += 4;
            }
            if ((flags & 0x04) != 0) p += 4;
            for (var i = 0; i < count && p <= cPos + cSz; i++) {
              if ((flags & 0x100) != 0) p += 4;
              var sSize = defaultSampleSize;
              if ((flags & 0x200) != 0 && p + 4 <= cPos + cSz) {
                sSize = _u32(data, p);
                p += 4;
              }
              sampleSizes.add(sSize);
              if ((flags & 0x400) != 0) p += 4;
              if ((flags & 0x800) != 0) p += 4;
            }
          } else if (cTy == 'senc') {
            sencPos = cPos;
            sencEnd = cPos + sz;
          }
        });

        if (sencPos == null || dataOffset == null || sampleSizes.isEmpty) return;
        var curOffset = baseDataOffset + dataOffset!;
        final samples = <({int offset, int size})>[];
        for (final szItem in sampleSizes) {
          samples.add((offset: curOffset, size: szItem));
          curOffset += szItem;
        }
        _decryptSencSamples(
          data: data,
          cipher: cipher,
          key: key,
          sencPos: sencPos!,
          sencEnd: sencEnd,
          defaultIvLen: defaultIvLen,
          samples: samples,
        );
      });
    }
    return data;
  }
}
