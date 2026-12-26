import 'dart:math' as math;
import 'dart:typed_data';

/// 轻量级 H.264 / H.265 (HEVC) SPS 分辨率与 PTS 解析器（从 MPEG-TS 前几 KB 提取真实编码 `width × height`，零解码开销）
///
/// 用于识别同域名、同命名模式、同 `PAT/PMT` 指纹但视频分辨率或时间轴与正片不同的中插广告切片。
class H264SpsParser {
  H264SpsParser._();

  static ({int width, int height, int profile, int level})? parseResolutionFromTs(
    Uint8List tsBytes, {
    Set<int>? videoPids,
  }) {
    if (tsBytes.length < 188) return null;
    var sync = -1;
    final limit = math.min(tsBytes.length - 188, 2048);
    for (var i = 0; i <= limit; i++) {
      if (tsBytes[i] == 0x47 && (i + 188 >= tsBytes.length || tsBytes[i + 188] == 0x47)) {
        sync = i;
        break;
      }
    }
    if (sync < 0) return null;

    final builder = BytesBuilder(copy: false);
    for (var off = sync; off + 188 <= tsBytes.length; off += 188) {
      if (tsBytes[off] != 0x47) continue;
      final pid = ((tsBytes[off + 1] & 0x1F) << 8) | tsBytes[off + 2];
      if (videoPids != null && videoPids.isNotEmpty && !videoPids.contains(pid)) continue;
      if (videoPids == null && (pid == 0 || pid == 0x1FFF)) continue;
      final afc = (tsBytes[off + 3] >> 4) & 0x03;
      if (afc == 2 || afc == 0) continue;
      final start = afc == 3 ? 5 + tsBytes[off + 4] : 4;
      if (start < 188) {
        builder.add(Uint8List.sublistView(tsBytes, off + start, off + 188));
      }
    }
    return parseResolutionFromAnnexB(builder.takeBytes());
  }

  /// 从 MPEG-TS 前几 KB 提取首个视频 PES 包的 PTS（秒）；无法解析返回 null
  static double? parseFirstPtsFromTs(Uint8List tsBytes, {Set<int>? videoPids}) {
    if (tsBytes.length < 188) return null;
    for (var off = 0; off + 188 <= tsBytes.length; off += 188) {
      if (tsBytes[off] != 0x47) continue;
      final pid = ((tsBytes[off + 1] & 0x1F) << 8) | tsBytes[off + 2];
      if (videoPids != null && videoPids.isNotEmpty && !videoPids.contains(pid)) continue;
      if (videoPids == null && (pid == 0 || pid == 0x1FFF)) continue;
      final afc = (tsBytes[off + 3] >> 4) & 0x03;
      if (afc == 2 || afc == 0) continue;
      final start = afc == 3 ? 5 + tsBytes[off + 4] : 4;
      if (start + 14 > 188) continue;
      if (tsBytes[off + start] == 0x00 &&
          tsBytes[off + start + 1] == 0x00 &&
          tsBytes[off + start + 2] == 0x01 &&
          (tsBytes[off + start + 7] & 0x80) != 0) {
        final b0 = tsBytes[off + start + 9];
        final b1 = tsBytes[off + start + 10];
        final b2 = tsBytes[off + start + 11];
        final b3 = tsBytes[off + start + 12];
        final b4 = tsBytes[off + start + 13];
        final pts90k = ((b0 & 0x0E) * 536870912) +
            (b1 << 22) +
            ((b2 & 0xFE) << 14) +
            (b3 << 7) +
            (b4 >> 1);
        return pts90k / 90000.0;
      }
    }
    return null;
  }

  /// 从 MPEG-TS 前几 KB 数据解析首个 `PMT` 的 `(streamTypes, elementaryPids)` 指纹；无法解析返回 null
  static ({Set<int> streamTypes, Set<int> pids})? parseTsCodecFingerprint(Uint8List bytes) {
    final parsed = _scanPatAndPmt(bytes);
    if (parsed == null || parsed.streamTypes.isEmpty) return null;
    return (streamTypes: parsed.streamTypes, pids: parsed.pids);
  }

  /// 解析 MPEG-TS 复合指纹（`PAT/PMT` 流编码 + H.264/HEVC 视频 PID SPS 分辨率 `width × height` + 首个视频 PTS）
  static ({Set<int> streamTypes, Set<int> pids, int? width, int? height, double? firstPts})? parseTsMediaFingerprint(
    Uint8List bytes,
  ) {
    final pmt = _scanPatAndPmt(bytes);
    if (pmt == null || pmt.streamTypes.isEmpty) return null;
    final allVideoPids = <int>{...pmt.h264Pids, ...pmt.hevcPids};
    final videoPids = allVideoPids.isEmpty ? null : allVideoPids;
    final esBytes = _extractElementaryBytes(bytes, videoPids: videoPids);
    final res = esBytes == null
        ? null
        : (pmt.hevcPids.isNotEmpty && pmt.h264Pids.isEmpty
            ? parseHevcResolutionFromAnnexB(esBytes)
            : (parseResolutionFromAnnexB(esBytes) ?? parseHevcResolutionFromAnnexB(esBytes)));
    final pts = parseFirstPtsFromTs(bytes, videoPids: videoPids);
    return (streamTypes: pmt.streamTypes, pids: pmt.pids, width: res?.width, height: res?.height, firstPts: pts);
  }

  static Uint8List? _extractElementaryBytes(Uint8List tsBytes, {Set<int>? videoPids}) {
    if (tsBytes.length < 188) return null;
    var sync = -1;
    final limit = math.min(tsBytes.length - 188, 2048);
    for (var i = 0; i <= limit; i++) {
      if (tsBytes[i] == 0x47 && (i + 188 >= tsBytes.length || tsBytes[i + 188] == 0x47)) {
        sync = i;
        break;
      }
    }
    if (sync < 0) return null;
    final builder = BytesBuilder(copy: false);
    for (var off = sync; off + 188 <= tsBytes.length; off += 188) {
      if (tsBytes[off] != 0x47) continue;
      final pid = ((tsBytes[off + 1] & 0x1F) << 8) | tsBytes[off + 2];
      if (videoPids != null && videoPids.isNotEmpty && !videoPids.contains(pid)) continue;
      if (videoPids == null && (pid == 0 || pid == 0x1FFF)) continue;
      final afc = (tsBytes[off + 3] >> 4) & 0x03;
      if (afc == 2 || afc == 0) continue;
      final start = afc == 3 ? 5 + tsBytes[off + 4] : 4;
      if (start < 188) builder.add(Uint8List.sublistView(tsBytes, off + start, off + 188));
    }
    return builder.takeBytes();
  }

  static ({Set<int> streamTypes, Set<int> pids, Set<int> h264Pids, Set<int> hevcPids})? _scanPatAndPmt(
    Uint8List bytes,
  ) {
    if (bytes.length < 188) return null;
    var sync = -1;
    final limit = math.min(bytes.length - 188, 2048);
    for (var i = 0; i <= limit; i++) {
      if (bytes[i] == 0x47 && (i + 188 >= bytes.length || bytes[i + 188] == 0x47)) {
        sync = i;
        break;
      }
    }
    if (sync < 0) return null;
    int? pmtPid;
    final pkts = <Uint8List>[];
    for (var off = sync; off + 188 <= bytes.length; off += 188) {
      if (bytes[off] != 0x47) continue;
      final pkt = Uint8List.sublistView(bytes, off, off + 188);
      pkts.add(pkt);
      if (pmtPid == null && (((pkt[1] & 0x1F) << 8) | pkt[2]) == 0) pmtPid = _extractPmtPidFromPat(pkt);
    }
    if (pmtPid == null) return null;
    for (final pkt in pkts) {
      if ((((pkt[1] & 0x1F) << 8) | pkt[2]) != pmtPid) continue;
      final parsed = _extractStreamsFromPmt(pkt);
      if (parsed != null && parsed.streamTypes.isNotEmpty) return parsed;
    }
    return null;
  }

  static int? _extractPmtPidFromPat(Uint8List pkt) {
    final start = _payloadStartOffset(pkt);
    if (start == null || start + 12 >= 188) return null;
    final sec = start + 1 + pkt[start];
    if (sec + 12 >= 188 || pkt[sec] != 0x00) return null;
    final secLen = ((pkt[sec + 1] & 0x0F) << 8) | pkt[sec + 2];
    final end = math.min(188, sec + 3 + secLen - 4);
    for (var p = sec + 8; p + 4 <= end; p += 4) {
      final progNum = (pkt[p] << 8) | pkt[p + 1];
      final pid = ((pkt[p + 2] & 0x1F) << 8) | pkt[p + 3];
      if (progNum != 0 && pid > 0) return pid;
    }
    return null;
  }

  static ({Set<int> streamTypes, Set<int> pids, Set<int> h264Pids, Set<int> hevcPids})? _extractStreamsFromPmt(
    Uint8List pkt,
  ) {
    final start = _payloadStartOffset(pkt);
    if (start == null || start + 14 >= 188) return null;
    final sec = start + 1 + pkt[start];
    if (sec + 12 >= 188 || pkt[sec] != 0x02) return null;
    final secLen = ((pkt[sec + 1] & 0x0F) << 8) | pkt[sec + 2];
    final end = math.min(188, sec + 3 + secLen - 4);
    if (sec + 12 > end) return null;
    final piLen = ((pkt[sec + 10] & 0x0F) << 8) | pkt[sec + 11];
    final types = <int>{};
    final pids = <int>{};
    final h264Pids = <int>{};
    final hevcPids = <int>{};
    for (var p = sec + 12 + piLen; p + 5 <= end;) {
      final st = pkt[p];
      final ep = ((pkt[p + 1] & 0x1F) << 8) | pkt[p + 2];
      final esLen = ((pkt[p + 3] & 0x0F) << 8) | pkt[p + 4];
      types.add(st);
      pids.add(ep);
      if (st == 0x1B) h264Pids.add(ep);
      if (st == 0x24) hevcPids.add(ep);
      p += 5 + esLen;
    }
    return (streamTypes: types, pids: pids, h264Pids: h264Pids, hevcPids: hevcPids);
  }

  static int? _payloadStartOffset(Uint8List pkt) {
    if ((pkt[1] & 0x40) == 0) return null;
    final afc = (pkt[3] >> 4) & 0x03;
    if (afc == 1) return 4;
    if (afc == 3) {
      final start = 5 + pkt[4];
      return start < 188 ? start : null;
    }
    return null;
  }

  /// 从 HEVC (H.265) Annex-B 字节流中查找首个 SPS (NAL type 33) 并解出裁剪后宽高
  static ({int width, int height, int profile, int level})? parseHevcResolutionFromAnnexB(Uint8List es) {
    for (var i = 0; i + 16 < es.length; i++) {
      final hdr = (es[i] == 0 && es[i + 1] == 0 && es[i + 2] == 1)
          ? 3
          : ((i + 4 < es.length && es[i] == 0 && es[i + 1] == 0 && es[i + 2] == 0 && es[i + 3] == 1) ? 4 : 0);
      if (hdr == 0 || ((es[i + hdr] >> 1) & 0x3F) != 33) continue;
      final parsed = _decodeHevcSps(es, i + hdr + 2);
      if (parsed != null && parsed.width > 0 && parsed.height > 0) return parsed;
    }
    return null;
  }

  static ({int width, int height, int profile, int level})? _decodeHevcSps(Uint8List es, int offset) {
    try {
      final rbsp = <int>[];
      final end = math.min(es.length, offset + 128);
      for (var k = offset; k < end; k++) {
        if (k + 2 < es.length && es[k] == 0 && es[k + 1] == 0 && es[k + 2] == 3) {
          rbsp.addAll(const [0, 0]);
          k += 2;
        } else {
          rbsp.add(es[k]);
        }
      }
      final reader = _BitReader(rbsp);
      reader.readBits(4); // sps_video_parameter_set_id
      final maxSubLayersMinus1 = reader.readBits(3);
      reader.readBits(1); // sps_temporal_id_nesting_flag
      reader.readBits(3); // general_profile_space + general_tier_flag
      final profile = reader.readBits(5);
      for (var i = 0; i < 4; i++) {
        reader.readBits(8); // general_profile_compatibility_flag[32]
      }
      for (var i = 0; i < 6; i++) {
        reader.readBits(8); // general_constraint_indicator_flags[48]
      }
      final level = reader.readBits(8);
      final subProf = List<int>.filled(maxSubLayersMinus1, 0);
      final subLvl = List<int>.filled(maxSubLayersMinus1, 0);
      for (var i = 0; i < maxSubLayersMinus1; i++) {
        subProf[i] = reader.readBits(1);
        subLvl[i] = reader.readBits(1);
      }
      if (maxSubLayersMinus1 > 0) {
        for (var i = maxSubLayersMinus1; i < 8; i++) {
          reader.readBits(2);
        }
      }
      for (var i = 0; i < maxSubLayersMinus1; i++) {
        if (subProf[i] == 1) {
          for (var b = 0; b < 11; b++) {
            reader.readBits(8);
          }
        }
        if (subLvl[i] == 1) reader.readBits(8);
      }
      reader.readUE(); // sps_seq_parameter_set_id
      final chromaFormatIdc = reader.readUE();
      if (chromaFormatIdc == 3) reader.readBits(1);
      final picWidth = reader.readUE();
      final picHeight = reader.readUE();
      var cl = 0, cr = 0, ct = 0, cb = 0;
      if (reader.readBits(1) == 1) {
        cl = reader.readUE();
        cr = reader.readUE();
        ct = reader.readUE();
        cb = reader.readUE();
      }
      final subW = (chromaFormatIdc == 1 || chromaFormatIdc == 2) ? 2 : 1;
      final subH = chromaFormatIdc == 1 ? 2 : 1;
      final width = picWidth - subW * (cl + cr);
      final height = picHeight - subH * (ct + cb);
      if (width < 64 || height < 64 || width > 8192 || height > 8192) return null;
      return (width: width, height: height, profile: profile, level: level);
    } catch (_) {
      return null;
    }
  }

  /// 从 H.264 Annex-B 字节流中查找首个 SPS (NAL type 7) 并解出裁剪后宽高
  static ({int width, int height, int profile, int level})? parseResolutionFromAnnexB(Uint8List es) {
    for (var i = 0; i + 10 < es.length; i++) {
      final hdr = (es[i] == 0 && es[i + 1] == 0 && es[i + 2] == 1)
          ? 3
          : ((i + 4 < es.length && es[i] == 0 && es[i + 1] == 0 && es[i + 2] == 0 && es[i + 3] == 1) ? 4 : 0);
      if (hdr == 0 || (es[i + hdr] & 0x1F) != 7) continue;
      final parsed = _decodeSps(es, i + hdr + 1);
      if (parsed != null && parsed.width > 0 && parsed.height > 0) return parsed;
    }
    return null;
  }

  static ({int width, int height, int profile, int level})? _decodeSps(Uint8List es, int offset) {
    try {
      final rbsp = <int>[];
      final end = math.min(es.length, offset + 72);
      for (var k = offset; k < end; k++) {
        if (k + 2 < es.length && es[k] == 0 && es[k + 1] == 0 && es[k + 2] == 3) {
          rbsp.addAll(const [0, 0]);
          k += 2;
        } else {
          rbsp.add(es[k]);
        }
      }
      final reader = _BitReader(rbsp);
      final profile = reader.readBits(8);
      reader.readBits(8); // constraint flags
      final level = reader.readBits(8);
      reader.readUE(); // seq_parameter_set_id
      var chromaFormatIdc = 1;
      if (const {100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135}.contains(profile)) {
        chromaFormatIdc = reader.readUE();
        if (chromaFormatIdc == 3) reader.readBits(1);
        reader.readUE();
        reader.readUE();
        reader.readBits(1);
        if (reader.readBits(1) == 1) {
          final count = chromaFormatIdc != 3 ? 8 : 12;
          for (var s = 0; s < count; s++) {
            if (reader.readBits(1) == 1) _skipScalingList(reader, s < 6 ? 16 : 64);
          }
        }
      }
      reader.readUE(); // log2_max_frame_num_minus4
      final pocType = reader.readUE();
      if (pocType == 0) {
        reader.readUE();
      } else if (pocType == 1) {
        reader.readBits(1);
        reader.readSE();
        reader.readSE();
        final n = reader.readUE();
        if (n > 256) return null;
        for (var j = 0; j < n; j++) {
          reader.readSE();
        }
      }
      reader.readUE(); // max_num_ref_frames
      reader.readBits(1); // gaps_in_frame_num_value_allowed_flag
      final widthInMbs = reader.readUE() + 1;
      final heightInMapUnits = reader.readUE() + 1;
      final frameMbsOnly = reader.readBits(1);
      if (frameMbsOnly == 0) reader.readBits(1);
      reader.readBits(1); // direct_8x8_inference_flag
      var cl = 0, cr = 0, ct = 0, cb = 0;
      if (reader.readBits(1) == 1) {
        cl = reader.readUE();
        cr = reader.readUE();
        ct = reader.readUE();
        cb = reader.readUE();
      }
      final cropUnitX = chromaFormatIdc == 0 ? 1 : 2;
      final cropUnitY = (chromaFormatIdc == 0 ? 1 : 2) * (2 - frameMbsOnly);
      final width = widthInMbs * 16 - (cl + cr) * cropUnitX;
      final height = (2 - frameMbsOnly) * heightInMapUnits * 16 - (ct + cb) * cropUnitY;
      if (width < 64 || height < 64 || width > 8192 || height > 8192) return null;
      return (width: width, height: height, profile: profile, level: level);
    } catch (_) {
      return null;
    }
  }

  static void _skipScalingList(_BitReader reader, int size) {
    var last = 8;
    var next = 8;
    for (var j = 0; j < size; j++) {
      if (next != 0) next = (last + reader.readSE() + 256) % 256;
      last = next == 0 ? last : next;
    }
  }
}

class _BitReader {
  final List<int> _data;
  int _bitPos = 0;
  _BitReader(this._data);

  int readBits(int n) {
    var val = 0;
    for (var i = 0; i < n; i++) {
      final byteIdx = _bitPos >> 3;
      if (byteIdx >= _data.length) throw StateError('eof');
      val = (val << 1) | ((_data[byteIdx] >> (7 - (_bitPos & 7))) & 1);
      _bitPos++;
    }
    return val;
  }

  int readUE() {
    var zeros = 0;
    while (readBits(1) == 0) {
      zeros++;
      if (zeros > 31) throw StateError('invalid ue');
    }
    return ((1 << zeros) - 1) + (zeros > 0 ? readBits(zeros) : 0);
  }

  int readSE() {
    final u = readUE();
    return (u & 1) == 1 ? ((u + 1) >> 1) : -(u >> 1);
  }
}
