import 'dart:convert';
import 'dart:typed_data';
import 'disc_models.dart';

/// 解析蓝光 `BDMV/PLAYLIST/*.mpls` 与 DVD `VIDEO_TS/VTS_*.IFO` 标题清单
class BdmvMplsParser {
  BdmvMplsParser._();

  static final RegExp _mplsMagic = RegExp(r'^MPLS0[123]00$');

  /// 解析单个 `.mpls` 字节，提取 PlayItem 片段、总时长及音轨/字幕语言码
  static ({
    List<String> clipIds,
    double durationSeconds,
    List<String> audioLanguages,
    List<String> subtitleLanguages,
  })? parseMpls(Uint8List b) {
    if (b.length < 40) return null;
    final magic = ascii.decode(b.sublist(0, 8), allowInvalid: true);
    if (!_mplsMagic.hasMatch(magic)) return null;

    final playListStart = _u32Be(b, 8);
    if (playListStart + 10 > b.length) return null;

    final playItemCount = _u16Be(b, playListStart + 6);
    var cursor = playListStart + 10;
    final clipIds = <String>[];
    final audioLangs = <String>{};
    final subLangs = <String>{};
    var totalTicks45k = 0;

    for (var i = 0; i < playItemCount && cursor + 2 <= b.length; i++) {
      final itemLen = _u16Be(b, cursor);
      final body = cursor + 2;
      if (itemLen < 22 || body + itemLen > b.length) break;

      final clipId = ascii.decode(b.sublist(body, body + 5), allowInvalid: true).trim();
      final inTime = _u32Be(b, body + 14);
      final outTime = _u32Be(b, body + 18);
      if (outTime > inTime) {
        totalTicks45k += outTime - inTime;
      }
      if (clipId.isNotEmpty) clipIds.add(clipId);

      // 解析 STN_table 音轨/字幕语言码
      final stnOff = _findStnTableOffset(b, body, body + itemLen);
      if (stnOff != null && stnOff + 16 <= body + itemLen) {
        _parseStnLanguages(b, stnOff, body + itemLen, audioLangs, subLangs);
      }

      cursor = body + itemLen;
    }

    if (clipIds.isEmpty) return null;
    return (
      clipIds: clipIds,
      durationSeconds: totalTicks45k / 45000.0,
      audioLanguages: audioLangs.toList(growable: false),
      subtitleLanguages: subLangs.toList(growable: false),
    );
  }

  static int? _findStnTableOffset(Uint8List b, int bodyStart, int bodyEnd) {
    // PlayItem 固定前 22B（5 clip + 4 codec + 2 flags + 1 ref + 2 stc + 4 in + 4 out）+ UO_mask(8) + flags(1) + pad(1) = 32B
    final posAfterFlags = bodyStart + 32;
    if (posAfterFlags + 2 > bodyEnd) return null;
    final stillMode = b[posAfterFlags - 1];
    final p = posAfterFlags + 2 + (stillMode == 1 ? 0 : 0);
    // multi_angle(1) 判定：如果 playItemFlags bit4 (0x10) 设置则存在额外角度列表，简化保守扫描 StnTable 长度
    if (p + 16 <= bodyEnd) {
      final stnLen = _u16Be(b, p);
      if (stnLen >= 14 && p + 2 + stnLen <= bodyEnd) return p;
    }
    return null;
  }

  static void _parseStnLanguages(
    Uint8List b,
    int stnOff,
    int limit,
    Set<String> audioLangs,
    Set<String> subLangs,
  ) {
    if (stnOff + 16 > limit) return;
    final numVideo = b[stnOff + 4];
    final numAudio = b[stnOff + 5];
    final numPg = b[stnOff + 6];
    var p = stnOff + 16;

    void skipStreamEntries(int count, Set<String>? langOut) {
      for (var i = 0; i < count && p + 2 <= limit; i++) {
        final entryLen = b[p];
        p += 1 + entryLen;
        if (p >= limit) break;
        final attrLen = b[p];
        final attrStart = p + 1;
        if (langOut != null && attrLen >= 5 && attrStart + 5 <= limit) {
          final codingType = b[attrStart];
          if (_isAudioOrSubCoding(codingType)) {
            final lang = ascii.decode(b.sublist(attrStart + 2, attrStart + 5), allowInvalid: true).trim();
            if (RegExp(r'^[a-zA-Z]{2,3}$').hasMatch(lang)) {
              langOut.add(lang.toLowerCase());
            }
          }
        }
        p += 1 + attrLen;
      }
    }

    skipStreamEntries(numVideo, null);
    skipStreamEntries(numAudio, audioLangs);
    skipStreamEntries(numPg, subLangs);
  }

  static bool _isAudioOrSubCoding(int t) =>
      (t >= 0x80 && t <= 0x86) || t == 0x90 || t == 0x91 || t == 0x92 || t == 0xA1 || t == 0xA2;

  /// 解析 DVD `VIDEO_TS/VTS_XX_0.IFO` 主 PGC 时长（秒）
  static double parseDvdIfoDurationSeconds(Uint8List b) {
    if (b.length < 0xD0) return 0;
    final magic = ascii.decode(b.sublist(0, 12), allowInvalid: true);
    if (magic != 'DVDVIDEO-VTS') return 0;
    final pgcitSec = _u32Be(b, 0xCC);
    final pgcitOff = pgcitSec * 2048;
    if (pgcitSec <= 0 || pgcitOff + 16 > b.length) return 0;
    final pgcCount = _u16Be(b, pgcitOff);
    var maxSec = 0.0;
    for (var i = 0; i < pgcCount && pgcitOff + 8 + i * 8 + 8 <= b.length; i++) {
      final rel = _u32Be(b, pgcitOff + 8 + i * 8 + 4);
      final pgcOff = pgcitOff + rel;
      if (pgcOff + 8 > b.length) continue;
      final hh = _bcd(b[pgcOff + 4]);
      final mm = _bcd(b[pgcOff + 5]);
      final ss = _bcd(b[pgcOff + 6]);
      final sec = hh * 3600.0 + mm * 60.0 + ss;
      if (sec > maxSec) maxSec = sec;
    }
    return maxSec;
  }

  /// 对解析出来的标题清单按正片时长降序排序
  static List<DiscTitle> sortTitlesByFeaturePriority(List<DiscTitle> titles) {
    final copy = List<DiscTitle>.from(titles);
    copy.sort((a, b) {
      final cmp = b.durationSeconds.compareTo(a.durationSeconds);
      return cmp != 0 ? cmp : b.logicalByteLength.compareTo(a.logicalByteLength);
    });
    return copy;
  }

  static int _bcd(int v) => ((v >> 4) * 10) + (v & 0x0F);
  static int _u16Be(Uint8List b, int p) => (b[p] << 8) | b[p + 1];
  static int _u32Be(Uint8List b, int p) => (b[p] << 24) | (b[p + 1] << 16) | (b[p + 2] << 8) | b[p + 3];
}
