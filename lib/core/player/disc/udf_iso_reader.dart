import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import '../streaming/range_byte_source.dart';
import 'disc_models.dart';

/// 轻量级只读 UDF / ISO9660 镜像目录解析器（仅读取卷描述符与目录 ICB，不下载媒体主体）
class UdfIsoReader {
  UdfIsoReader._();

  static const int _sectorSize = 2048;
  static const int _maxDirDepth = 12;
  static const int _maxEntries = 4096;

  static Future<List<DiscVirtualFile>> listFiles(RangeByteSource source) async {
    if (source.totalLength < 17 * _sectorSize) return const [];
    final udfFiles = await _tryReadUdf(source);
    if (udfFiles.isNotEmpty) return udfFiles;
    return _tryReadIso9660(source);
  }

  static Future<Uint8List> readVirtualFile(RangeByteSource source, DiscVirtualFile file, {int? maxBytes}) async {
    if (file.length <= 0) return Uint8List(0);
    final count = maxBytes != null ? math.min(file.length, maxBytes) : file.length;
    return source.readRange(file.offset, file.offset + count - 1);
  }

  static Future<List<DiscVirtualFile>> _tryReadUdf(RangeByteSource source) async {
    final totalSectors = source.totalLength ~/ _sectorSize;
    Uint8List? avdp;
    for (final sec in [256, totalSectors - 256, totalSectors - 1]) {
      if (sec <= 16 || sec >= totalSectors) continue;
      final buf = await _readSector(source, sec);
      if (buf.length >= 32 && _u16Le(buf, 0) == 2) {
        avdp = buf;
        break;
      }
    }
    if (avdp == null) return const [];

    final vdsLen = _u32Le(avdp, 16);
    final vdsLoc = _u32Le(avdp, 20);
    final vdsSectors = math.min(32, (vdsLen + _sectorSize - 1) ~/ _sectorSize);
    if (vdsLoc <= 0 || vdsSectors <= 0 || vdsLoc + vdsSectors > totalSectors) return const [];

    final vdsBytes = await source.readRange(vdsLoc * _sectorSize, (vdsLoc + vdsSectors) * _sectorSize - 1);
    int? partStartSec;
    int fsdExtentLoc = 0;
    int fsdExtentLen = 0;

    for (var s = 0; s < vdsSectors; s++) {
      final off = s * _sectorSize;
      if (off + 512 > vdsBytes.length) break;
      final tagId = _u16Le(vdsBytes, off);
      if (tagId == 8) break; // Terminating Descriptor
      if (tagId == 5 && off + 196 <= vdsBytes.length) {
        partStartSec = _u32Le(vdsBytes, off + 188);
      } else if (tagId == 6 && off + 264 <= vdsBytes.length) {
        // Logical Volume Descriptor: File Set Descriptor long_ad at offset 248 (len@248, loc@252)
        fsdExtentLen = _u32Le(vdsBytes, off + 248);
        fsdExtentLoc = _u32Le(vdsBytes, off + 252);
      }
    }
    if (partStartSec == null || fsdExtentLen <= 0) return const [];

    final fsdSec = partStartSec + fsdExtentLoc;
    if (fsdSec >= totalSectors) return const [];
    final fsd = await _readSector(source, fsdSec);
    if (fsd.length < 416 || _u16Le(fsd, 0) != 256) return const [];

    final rootIcbLen = _u32Le(fsd, 400);
    final rootIcbLoc = _u32Le(fsd, 404);
    if (rootIcbLen <= 0) return const [];

    final files = <DiscVirtualFile>[];
    await _walkUdfDir(source, partStartSec, rootIcbLoc, '', 0, files);
    return files;
  }

  static Future<void> _walkUdfDir(
    RangeByteSource source,
    int partStartSec,
    int icbBlock,
    String prefix,
    int depth,
    List<DiscVirtualFile> out,
  ) async {
    if (depth > _maxDirDepth || out.length >= _maxEntries) return;
    final entry = await _readUdfFileEntry(source, partStartSec + icbBlock);
    if (entry == null) return;
    final dirBytes = entry.inlineData ?? await _readUdfExtents(source, partStartSec, entry.extents, entry.infoLen);
    if (dirBytes.isEmpty) return;

    var pos = 0;
    while (pos + 38 <= dirBytes.length && out.length < _maxEntries) {
      final tagId = _u16Le(dirBytes, pos);
      if (tagId != 257) break;
      final chars = dirBytes[pos + 18];
      final lIu = _u16Le(dirBytes, pos + 36);
      final fidLen = ((38 + lIu + chars + 3) ~/ 4) * 4;
      if (fidLen <= 0 || pos + fidLen > dirBytes.length) break;

      final fileChar = dirBytes[pos + 18];
      final nameLen = dirBytes[pos + 19];
      final childIcbLoc = _u32Le(dirBytes, pos + 24);
      final nameStart = pos + 38 + lIu;
      if (nameStart + nameLen <= pos + fidLen && (fileChar & 0x08) == 0 && (fileChar & 0x04) == 0) {
        final name = _decodeUdfName(dirBytes, nameStart, nameLen);
        if (name.isNotEmpty && name != '.' && name != '..') {
          final childPath = prefix.isEmpty ? name : '$prefix/$name';
          if ((fileChar & 0x02) != 0) {
            await _walkUdfDir(source, partStartSec, childIcbLoc, childPath, depth + 1, out);
          } else {
            final fe = await _readUdfFileEntry(source, partStartSec + childIcbLoc);
            if (fe != null && fe.extents.isNotEmpty) {
              out.add(DiscVirtualFile(
                path: childPath,
                offset: (partStartSec + fe.extents.first.block) * _sectorSize,
                length: fe.infoLen,
              ));
            }
          }
        }
      }
      pos += fidLen;
    }
  }

  static Future<({int infoLen, List<({int block, int len})> extents, Uint8List? inlineData})?> _readUdfFileEntry(
    RangeByteSource source,
    int sector,
  ) async {
    final buf = await _readSector(source, sector);
    if (buf.length < 176) return null;
    final tagId = _u16Le(buf, 0);
    if (tagId != 261 && tagId != 266) return null; // FE or Extended FE
    final icbFlags = _u16Le(buf, 18 + 18);
    final adType = icbFlags & 0x07;
    final infoLen = _u64Le(buf, 56);
    final baseHeader = tagId == 266 ? 216 : 176;
    if (buf.length < baseHeader) return null;
    final lEa = _u32Le(buf, baseHeader - 8);
    final lAd = _u32Le(buf, baseHeader - 4);
    final adStart = baseHeader + lEa;
    if (adStart + lAd > buf.length) return null;

    if (adType == 3) {
      return (infoLen: infoLen, extents: const <({int block, int len})>[], inlineData: Uint8List.sublistView(buf, adStart, adStart + lAd));
    }
    final extents = <({int block, int len})>[];
    if (adType == 0) {
      for (var p = adStart; p + 8 <= adStart + lAd; p += 8) {
        final len = _u32Le(buf, p) & 0x3FFFFFFF;
        final block = _u32Le(buf, p + 4);
        if (len > 0) extents.add((block: block, len: len));
      }
    } else if (adType == 1) {
      for (var p = adStart; p + 16 <= adStart + lAd; p += 16) {
        final len = _u32Le(buf, p) & 0x3FFFFFFF;
        final block = _u32Le(buf, p + 4);
        if (len > 0) extents.add((block: block, len: len));
      }
    }
    return (infoLen: infoLen, extents: extents, inlineData: null);
  }

  static Future<Uint8List> _readUdfExtents(
    RangeByteSource source,
    int partStartSec,
    List<({int block, int len})> extents,
    int infoLen,
  ) async {
    if (extents.isEmpty || infoLen <= 0 || infoLen > 8 * 1024 * 1024) return Uint8List(0);
    final builder = BytesBuilder(copy: false);
    var rem = infoLen;
    for (final ex in extents) {
      if (rem <= 0) break;
      final take = math.min(rem, ex.len);
      final off = (partStartSec + ex.block) * _sectorSize;
      builder.add(await source.readRange(off, off + take - 1));
      rem -= take;
    }
    return builder.takeBytes();
  }

  static Future<List<DiscVirtualFile>> _tryReadIso9660(RangeByteSource source) async {
    final pvd = await _readSector(source, 16);
    if (pvd.length < 190 || pvd[0] != 1 || String.fromCharCodes(pvd.sublist(1, 6)) != 'CD001') {
      return const [];
    }
    final rootExtent = _u32Le(pvd, 156 + 2);
    final rootSize = _u32Le(pvd, 156 + 10);
    if (rootExtent <= 0 || rootSize <= 0) return const [];

    final out = <DiscVirtualFile>[];
    await _walkIso9660Dir(source, rootExtent, rootSize, '', 0, out);
    return out;
  }

  static Future<void> _walkIso9660Dir(
    RangeByteSource source,
    int extentSec,
    int dataLen,
    String prefix,
    int depth,
    List<DiscVirtualFile> out,
  ) async {
    if (depth > _maxDirDepth || dataLen <= 0 || dataLen > 4 * 1024 * 1024 || out.length >= _maxEntries) return;
    final start = extentSec * _sectorSize;
    final buf = await source.readRange(start, start + dataLen - 1);
    var pos = 0;

    while (pos < buf.length && out.length < _maxEntries) {
      final recLen = buf[pos];
      if (recLen == 0) {
        final nextSec = ((pos ~/ _sectorSize) + 1) * _sectorSize;
        if (nextSec >= buf.length) break;
        pos = nextSec;
        continue;
      }
      if (pos + recLen > buf.length || recLen < 34) break;
      final flags = buf[pos + 25];
      final idLen = buf[pos + 32];
      final childExtent = _u32Le(buf, pos + 2);
      final childLen = _u32Le(buf, pos + 10);
      if (idLen > 0 && pos + 33 + idLen <= pos + recLen) {
        final isSpecial = idLen == 1 && (buf[pos + 33] == 0 || buf[pos + 33] == 1);
        if (!isSpecial) {
          var name = utf8.decode(buf.sublist(pos + 33, pos + 33 + idLen), allowMalformed: true);
          final semi = name.indexOf(';');
          if (semi >= 0) name = name.substring(0, semi);
          final childPath = prefix.isEmpty ? name : '$prefix/$name';
          if ((flags & 0x02) != 0) {
            await _walkIso9660Dir(source, childExtent, childLen, childPath, depth + 1, out);
          } else {
            out.add(DiscVirtualFile(path: childPath, offset: childExtent * _sectorSize, length: childLen));
          }
        }
      }
      pos += recLen;
    }
  }

  static Future<Uint8List> _readSector(RangeByteSource source, int sector) async {
    final off = sector * _sectorSize;
    if (off + _sectorSize > source.totalLength) return Uint8List(0);
    return source.readRange(off, off + _sectorSize - 1);
  }

  static String _decodeUdfName(Uint8List b, int start, int len) {
    if (len <= 1 || start + len > b.length) return '';
    final compId = b[start];
    if (compId == 8) {
      return latin1.decode(b.sublist(start + 1, start + len), allowInvalid: true);
    }
    if (compId == 16) {
      final units = <int>[];
      for (var i = start + 1; i + 1 < start + len; i += 2) {
        units.add((b[i] << 8) | b[i + 1]);
      }
      return String.fromCharCodes(units);
    }
    return utf8.decode(b.sublist(start, start + len), allowMalformed: true);
  }

  static int _u16Le(Uint8List b, int p) => b[p] | (b[p + 1] << 8);
  static int _u32Le(Uint8List b, int p) => b[p] | (b[p + 1] << 8) | (b[p + 2] << 16) | (b[p + 3] << 24);
  static int _u64Le(Uint8List b, int p) => _u32Le(b, p) + _u32Le(b, p + 4) * 4294967296;
}
