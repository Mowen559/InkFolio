import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/disc/bdmv_mpls_parser.dart';
import 'package:deepcloud_mobile/core/player/disc/disc_models.dart';
import 'package:deepcloud_mobile/core/player/disc/udf_iso_reader.dart';
import 'package:deepcloud_mobile/core/player/streaming/range_byte_source.dart';

void _writeU32Le(Uint8List b, int p, int v) {
  b[p] = v & 0xFF;
  b[p + 1] = (v >> 8) & 0xFF;
  b[p + 2] = (v >> 16) & 0xFF;
  b[p + 3] = (v >> 24) & 0xFF;
}

void _writeU32Be(Uint8List b, int p, int v) {
  b[p] = (v >> 24) & 0xFF;
  b[p + 1] = (v >> 16) & 0xFF;
  b[p + 2] = (v >> 8) & 0xFF;
  b[p + 3] = v & 0xFF;
}

void _writeU16Be(Uint8List b, int p, int v) {
  b[p] = (v >> 8) & 0xFF;
  b[p + 1] = v & 0xFF;
}

Uint8List buildSyntheticMpls({
  required List<({String clipId, int durationSeconds})> clips,
  String audioLang = 'chi',
  String subLang = 'eng',
}) {
  final items = BytesBuilder();
  for (final c in clips) {
    final stn = BytesBuilder();
    // STN header 16B: length(2) + pad(2) + numVideo(1) + numAudio(1) + numPg(1) + pad(9)
    final body = BytesBuilder();
    // 1 audio entry: entryLen(1)=1 + pid(1)=0x11 + attrLen(1)=5 + coding(1)=0x81 + ch(1)=0 + lang(3)
    body.add([1, 0x11, 5, 0x81, 0, ...ascii.encode(audioLang)]);
    // 1 pg sub entry: entryLen(1)=1 + pid(1)=0x12 + attrLen(1)=5 + coding(1)=0x90 + ch(1)=0 + lang(3)
    body.add([1, 0x12, 5, 0x90, 0, ...ascii.encode(subLang)]);
    final bodyBytes = body.takeBytes();
    final stnHdr = Uint8List(16);
    _writeU16Be(stnHdr, 0, 14 + bodyBytes.length);
    stnHdr[4] = 0; // numVideo
    stnHdr[5] = 1; // numAudio
    stnHdr[6] = 1; // numPg
    stn.add(stnHdr);
    stn.add(bodyBytes);
    final stnBytes = stn.takeBytes();

    final itemBodyLen = 32 + 2 + stnBytes.length;
    final item = Uint8List(2 + itemBodyLen);
    _writeU16Be(item, 0, itemBodyLen);
    item.setRange(2, 7, ascii.encode(c.clipId.padRight(5).substring(0, 5)));
    _writeU32Be(item, 2 + 14, 45000);
    _writeU32Be(item, 2 + 18, 45000 + c.durationSeconds * 45000);
    _writeU16Be(item, 2 + 32, 0);
    item.setRange(2 + 34, 2 + 34 + stnBytes.length, stnBytes);
    items.add(item);
  }
  final itemBytes = items.takeBytes();
  final out = Uint8List(40 + 10 + itemBytes.length);
  out.setRange(0, 8, ascii.encode('MPLS0200'));
  _writeU32Be(out, 8, 40); // playListStart
  _writeU16Be(out, 46, clips.length);
  out.setRange(50, 50 + itemBytes.length, itemBytes);
  return out;
}

int _writeIsoDirRecord(Uint8List buf, int pos, String name, int extentSec, int dataLen, bool isDir) {
  final nameBytes = ascii.encode(name);
  var recLen = 33 + nameBytes.length;
  if (recLen.isOdd) recLen++;
  buf[pos] = recLen;
  _writeU32Le(buf, pos + 2, extentSec);
  _writeU32Le(buf, pos + 10, dataLen);
  buf[pos + 25] = isDir ? 0x02 : 0x00;
  buf[pos + 32] = nameBytes.length;
  buf.setRange(pos + 33, pos + 33 + nameBytes.length, nameBytes);
  return pos + recLen;
}

Uint8List buildSyntheticBdmvIso() {
  const sec = 2048;
  // 布局：16=PVD, 17=RootDir, 18=BDMVDir, 19=PLAYLISTDir, 20=STREAMDir,
  //      21=00001.mpls, 22=00002.mpls, 23=00001.m2ts (2 pkts), 24=00002.m2ts (2 pkts)
  final mplsMain = buildSyntheticMpls(clips: [(clipId: '00001', durationSeconds: 5400), (clipId: '00002', durationSeconds: 1800)]);
  final mplsMenu = buildSyntheticMpls(clips: [(clipId: '00002', durationSeconds: 12)]);

  Uint8List makeM2ts(int seed) {
    final buf = Uint8List(192 * 2);
    for (var p = 0; p < 2; p++) {
      final base = p * 192;
      buf[base + 4] = 0x47; // TS sync byte after 4B TP_extra_header
      for (var i = 1; i < 188; i++) {
        buf[base + 4 + i] = (seed + p * 31 + i) & 0xFF;
      }
    }
    return buf;
  }

  final m2ts1 = makeM2ts(10);
  final m2ts2 = makeM2ts(90);

  final img = Uint8List(26 * sec);
  // PVD at sector 16
  const pvdOff = 16 * sec;
  img[pvdOff] = 1;
  img.setRange(pvdOff + 1, pvdOff + 6, ascii.encode('CD001'));
  _writeU32Le(img, pvdOff + 158, 17); // rootExtent
  _writeU32Le(img, pvdOff + 166, sec); // rootSize

  // Sector 17: Root -> BDMV
  _writeIsoDirRecord(img, 17 * sec, 'BDMV', 18, sec, true);
  // Sector 18: BDMV -> PLAYLIST, STREAM
  var p = _writeIsoDirRecord(img, 18 * sec, 'PLAYLIST', 19, sec, true);
  _writeIsoDirRecord(img, p, 'STREAM', 20, sec, true);
  // Sector 19: PLAYLIST -> 00001.mpls;1, 00002.mpls;1
  p = _writeIsoDirRecord(img, 19 * sec, '00001.mpls;1', 21, mplsMain.length, false);
  _writeIsoDirRecord(img, p, '00002.mpls;1', 22, mplsMenu.length, false);
  // Sector 20: STREAM -> 00001.m2ts;1, 00002.m2ts;1
  p = _writeIsoDirRecord(img, 20 * sec, '00001.m2ts;1', 23, m2ts1.length, false);
  _writeIsoDirRecord(img, p, '00002.m2ts;1', 24, m2ts2.length, false);

  img.setRange(21 * sec, 21 * sec + mplsMain.length, mplsMain);
  img.setRange(22 * sec, 22 * sec + mplsMenu.length, mplsMenu);
  img.setRange(23 * sec, 23 * sec + m2ts1.length, m2ts1);
  img.setRange(24 * sec, 24 * sec + m2ts2.length, m2ts2);
  return img;
}

void main() {
  test('UdfIsoReader 与 BdmvMplsParser 正确解析 ISO9660+BDMV 标题并按正片时长排序', () async {
    final iso = buildSyntheticBdmvIso();
    final src = MemoryRangeByteSource(iso);
    final files = await UdfIsoReader.listFiles(src);
    expect(files.map((f) => f.path), containsAll(['BDMV/PLAYLIST/00001.mpls', 'BDMV/STREAM/00001.m2ts']));

    final mpls1 = files.firstWhere((f) => f.path.endsWith('00001.mpls'));
    final parsed1 = BdmvMplsParser.parseMpls(await UdfIsoReader.readVirtualFile(src, mpls1));
    expect(parsed1, isNotNull);
    expect(parsed1!.clipIds, ['00001', '00002']);
    expect(parsed1.durationSeconds, closeTo(7200.0, 0.1));
    expect(parsed1.audioLanguages, ['chi']);
    expect(parsed1.subtitleLanguages, ['eng']);

    final sorted = BdmvMplsParser.sortTitlesByFeaturePriority([
      const DiscTitle(id: '00002', name: 'Menu', durationSeconds: 12, clips: []),
      const DiscTitle(id: '00001', name: 'Main', durationSeconds: 7200, clips: []),
    ]);
    expect(sorted.first.id, '00001');
  });
}
