import 'dart:typed_data';

import 'package:deepcloud_mobile/core/player/png_hls_unwrapper.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _pngWithPayload(Uint8List payload) {
  final builder = BytesBuilder();
  builder.add(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]));
  void chunk(String type, List<int> data) {
    final len = ByteData(4)..setUint32(0, data.length);
    builder.add(len.buffer.asUint8List());
    builder.add(Uint8List.fromList(type.codeUnits));
    builder.add(Uint8List.fromList(data));
    builder.add(Uint8List(4)); // CRC 占位
  }

  chunk('IHDR', List<int>.filled(13, 0));
  chunk('IDAT', List<int>.filled(64, 0));
  chunk('roUd', payload);
  chunk('IEND', const []);
  return builder.takeBytes();
}

void main() {
  test('roUd 块被正确取出（真实源结构：IHDR | IDAT | roUd | IEND）', () {
    final ts = <int>[0x47];
    for (var i = 1; i < 188; i++) {
      ts.add(i & 0xFF);
    }
    final png = _pngWithPayload(Uint8List.fromList(ts));
    final payload = PngHlsUnwrapper.extractPayload(png);
    expect(payload, isNotNull);
    expect(payload!.length, 188);
    expect(payload[0], 0x47);
  });

  test('roUd 载荷的 1 字节前缀被剥掉，恢复 188 对齐（实测 seg0/seg1 同款）', () {
    final n = 3;
    final raw = <int>[0x00];
    for (var p = 0; p < n; p++) {
      for (var i = 0; i < 188; i++) {
        raw.add(i == 0 ? 0x47 : (p * 7 + i) & 0xFF);
      }
    }
    final bytes = Uint8List.fromList(raw);
    final normalized = PngHlsUnwrapper.normalizeTsPayload(bytes);
    expect(normalized.length, 188 * n);
    expect(normalized.length % 188, 0);
    expect(normalized[0], 0x47);
    expect(normalized[188], 0x47);
    expect(normalized[376], 0x47);
  });

  test('m3u8 文本载荷不被 TS 对齐破坏', () {
    final text = Uint8List.fromList('#EXTM3U\n#EXTINF:7.5,\nhttp://a/b.png\n'.codeUnits);
    final normalized = PngHlsUnwrapper.normalizeTsPayload(text);
    expect(String.fromCharCodes(normalized).startsWith('#EXTM3U'), isTrue);
  });

  test('PNG 伪装 HLS 识别', () {
    expect(PngHlsUnwrapper.looksLikeDisguisedHls('https://x/a/index.png'), isTrue);
    expect(PngHlsUnwrapper.looksLikeDisguisedHls('https://x/a/C-000.png?v=6&auth=1'), isTrue);
    expect(PngHlsUnwrapper.looksLikeDisguisedHls('https://x/a/index.m3u8'), isFalse);
    expect(PngHlsUnwrapper.looksLikeDisguisedHls(''), isFalse);
  });
}
