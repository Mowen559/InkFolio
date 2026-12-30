import 'dart:io';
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

  test('本地回环清单缺 ENDLIST 时补 ENDLIST 并去掉 MEDIA-SEQUENCE，已有 ENDLIST / master 清单不动', () {
    const playlist = '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:3\n'
        '#EXT-X-MEDIA-SEQUENCE:0\n#EXTINF:3.0,\na.png\n#EXTINF:3.0,\nb.png\n';
    final out = PngHlsUnwrapper.rewritePlaylistLines(
      playlistText: playlist,
      segmentReplacementUrls: const [
        'http://127.0.0.1:1/t/s0.ts',
        'http://127.0.0.1:1/t/s1.ts',
      ],
    );
    expect(out.contains('#EXT-X-MEDIA-SEQUENCE'), isFalse);
    expect(out.trim().endsWith('#EXT-X-ENDLIST'), isTrue);
    expect(out.contains('http://127.0.0.1:1/t/s0.ts'), isTrue);
    expect(out.contains('http://127.0.0.1:1/t/s1.ts'), isTrue);
    expect(out.contains('\na.png'), isFalse);

    const vod = '#EXTM3U\n#EXTINF:3.0,\na.png\n#EXT-X-ENDLIST\n';
    final out2 = PngHlsUnwrapper.rewritePlaylistLines(
      playlistText: vod,
      segmentReplacementUrls: const ['http://127.0.0.1:1/t/s0.ts'],
    );
    expect('#EXT-X-ENDLIST'.allMatches(out2).length, 1);

    const master = '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nhttps://x.example/v.m3u8\n';
    final out3 = PngHlsUnwrapper.rewritePlaylistLines(
      playlistText: master,
      segmentReplacementUrls: const [],
    );
    expect(out3.contains('#EXT-X-ENDLIST'), isFalse);
  });

  test('并发拼装：保序落盘且并发度受限（修复 95 秒串行卡「正在解析线路」）', () async {
    final dir = Directory.systemTemp.createTempSync('png_hls_conc_');
    try {
      final segments = List.generate(20, (i) => 'https://x.example/seg_$i.png');
      var active = 0;
      var maxActive = 0;
      Future<Uint8List?> fetcher(String url, Map<String, String> headers) async {
        active++;
        if (active > maxActive) maxActive = active;
        await Future<void>.delayed(const Duration(milliseconds: 15));
        active--;
        final idx = int.parse(RegExp(r'seg_(\d+)').firstMatch(url)!.group(1)!);
        return _pngWithPayload(Uint8List.fromList([0x47, idx]));
      }

      final target = File('${dir.path}${Platform.pathSeparator}out.ts');
      final res = await PngHlsUnwrapper.assembleSegmentsForTest(
        segments: segments,
        headers: const <String, String>{},
        target: target,
        fetcher: fetcher,
      );
      expect(res, target.path);
      expect(maxActive, greaterThan(1));
      expect(maxActive, lessThanOrEqualTo(PngHlsUnwrapper.segmentConcurrency));
      final bytes = target.readAsBytesSync();
      expect(bytes.length, 40);
      for (var i = 0; i < 20; i++) {
        expect(bytes[i * 2], 0x47);
        expect(bytes[i * 2 + 1], i);
      }
      PngHlsUnwrapper.clearCache();
    } finally {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  test('分片失败重试一次仍失败 → 返回 null 并删掉半成品 .ts', () async {
    final dir = Directory.systemTemp.createTempSync('png_hls_fail_');
    try {
      final segments = List.generate(6, (i) => 'https://x.example/seg_$i.png');
      final calls = <String, int>{};
      Future<Uint8List?> fetcher(String url, Map<String, String> headers) async {
        calls[url] = (calls[url] ?? 0) + 1;
        if (url.contains('seg_3')) return null;
        return _pngWithPayload(Uint8List.fromList([0x47, 1]));
      }

      final target = File('${dir.path}${Platform.pathSeparator}partial.ts');
      final res = await PngHlsUnwrapper.assembleSegmentsForTest(
        segments: segments,
        headers: const <String, String>{},
        target: target,
        fetcher: fetcher,
      );
      expect(res, isNull);
      expect(target.existsSync(), isFalse);
      expect(calls['https://x.example/seg_3.png'], 2);
      PngHlsUnwrapper.clearCache();
    } finally {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  test('流式清单改写：标签原样保留、分片按序替换成代理 URL', () {
    const playlist = '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:8\n#EXTINF:7.5,\nhttps://a/C-000.png\n#EXTINF:5.4,\nhttps://b/C-001.png\n#EXT-X-ENDLIST\n';
    final out = PngHlsUnwrapper.rewritePlaylistLines(
      playlistText: playlist,
      segmentReplacementUrls: const [
        'http://127.0.0.1:19896/proxy?url=u0&png2ts=1',
        'http://127.0.0.1:19896/proxy?url=u1&png2ts=1',
      ],
    );
    final lines = out.split('\n').where((l) => l.isNotEmpty).toList();
    expect(lines, [
      '#EXTM3U',
      '#EXT-X-VERSION:3',
      '#EXT-X-TARGETDURATION:8',
      '#EXTINF:7.5,',
      'http://127.0.0.1:19896/proxy?url=u0&png2ts=1',
      '#EXTINF:5.4,',
      'http://127.0.0.1:19896/proxy?url=u1&png2ts=1',
      '#EXT-X-ENDLIST',
    ]);
  });
}
