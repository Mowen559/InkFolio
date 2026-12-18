import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';
import 'package:deepcloud_mobile/core/player/hiker_cenc_proxy_handler.dart';
import 'package:deepcloud_mobile/core/player/mp4_cenc_decryptor.dart';
import 'package:deepcloud_mobile/core/player/streaming/cenc_range_proxy_service.dart';
import 'package:deepcloud_mobile/core/player/streaming/mp4_cenc_sample_index.dart';
import 'package:deepcloud_mobile/core/player/streaming/range_byte_source.dart';

List<int> _u32(int v) => [(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF];
List<int> _u16(int v) => [(v >> 8) & 0xFF, v & 0xFF];

List<int> _box(String type, List<int> body) {
  final sz = 8 + body.length;
  return [..._u32(sz), ...utf8.encode(type), ...body];
}

Uint8List _aesCtrEncrypt(Uint8List key, Uint8List iv8, Uint8List plain) {
  final iv16 = Uint8List(16)..setRange(0, 8, iv8);
  final out = Uint8List(plain.length);
  CTRStreamCipher(AESEngine())
    ..init(true, ParametersWithIV(KeyParameter(key), iv16))
    ..processBytes(plain, 0, plain.length, out, 0);
  return out;
}

void main() {
  const keyHex = '00112233445566778899aabbccddeeff';
  final key = Mp4CencDecryptor.hexToBytes(keyHex);

  setUp(CencRangeProxyService.clearCache);

  test('支持超过 64 MiB 且 moov 位于尾部的虚拟 MP4 Range 流式解密与样本中段拖动', () async {
    final iv1 = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
    final iv2 = Uint8List.fromList([9, 8, 7, 6, 5, 4, 3, 2]);
    final plain1 = Uint8List.fromList(utf8.encode('sample_one_0123456789_alpha_beta_gamma'));
    final plain2 = Uint8List.fromList(utf8.encode('sample_two_9876543210_delta_epsilon_zeta'));
    final enc1 = _aesCtrEncrypt(key, iv1, plain1);
    final enc2 = _aesCtrEncrypt(key, iv2, plain2);

    final ftyp = _box('ftyp', utf8.encode('isom\x00\x00\x02\x00isom'));
    const mdatBodyLen = 70 * 1024 * 1024; // 70 MiB > 64 MiB 上限
    final mdatStart = ftyp.length;
    final sample1Offset = mdatStart + 8 + 1024;
    final sample2Offset = mdatStart + 8 + 50 * 1024 * 1024;

    final frma = _box('frma', utf8.encode('hev1'));
    final tenc = _box('tenc', [0, 0, 0, 0, 0, 0, 1, 8, ...List.filled(16, 0)]);
    final sinf = _box('sinf', [...frma, ..._box('schi', tenc)]);
    final encv = _box('encv', [...List.filled(78, 0), ...sinf]);
    final stsd = _box('stsd', [0, 0, 0, 0, 0, 0, 0, 1, ...encv]);
    final stsz = _box('stsz', [0, 0, 0, 0, 0, 0, 0, 0, ..._u32(2), ..._u32(enc1.length), ..._u32(enc2.length)]);
    final stsc = _box('stsc', [0, 0, 0, 0, ..._u32(1), ..._u32(1), ..._u32(1), ..._u32(1)]);
    final stco = _box('stco', [0, 0, 0, 0, ..._u32(2), ..._u32(sample1Offset), ..._u32(sample2Offset)]);
    final senc = _box('senc', [0, 0, 0, 0, ..._u32(2), ...iv1, ...iv2]);
    final moov = _box('moov', _box('trak', _box('mdia', _box('minf', _box('stbl', [...stsd, ...stsz, ...stsc, ...stco, ...senc])))));

    final mdatHeader = Uint8List.fromList([..._u32(8 + mdatBodyLen), ...utf8.encode('mdat')]);
    final moovStart = mdatStart + 8 + mdatBodyLen;
    final totalBytes = moovStart + moov.length;

    Uint8List sliceVirtual(int start, int endInclusive) {
      final out = Uint8List(endInclusive - start + 1);
      for (var p = start; p <= endInclusive; p++) {
        int b = 0;
        if (p < ftyp.length) {
          b = ftyp[p];
        } else if (p >= mdatStart && p < mdatStart + 8) {
          b = mdatHeader[p - mdatStart];
        } else if (p >= sample1Offset && p < sample1Offset + enc1.length) {
          b = enc1[p - sample1Offset];
        } else if (p >= sample2Offset && p < sample2Offset + enc2.length) {
          b = enc2[p - sample2Offset];
        } else if (p >= moovStart) {
          b = moov[p - moovStart];
        }
        out[p - start] = b;
      }
      return out;
    }

    var upstreamSent = 0;
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));
    upstream.listen((req) async {
      if (req.method == 'HEAD') {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        req.response.contentLength = totalBytes;
        await req.response.close();
        return;
      }
      final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(req.headers.value(HttpHeaders.rangeHeader) ?? '')!;
      final s = int.parse(m.group(1)!);
      final e = int.parse(m.group(2)!);
      final chunk = sliceVirtual(s, e);
      upstreamSent += chunk.length;
      req.response.statusCode = HttpStatus.partialContent;
      req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $s-$e/$totalBytes');
      req.response.contentLength = chunk.length;
      req.response.add(chunk);
      await req.response.close();
    });

    final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => proxy.close(force: true));
    final client = HttpClient();
    addTearDown(client.close);
    proxy.listen((req) => CencRangeProxyService.handleRequest(req, client));

    final rawUrl = 'http://127.0.0.1:${upstream.port}/huge.mp4';
    final b64u = base64Url.encode(utf8.encode(rawUrl)).replaceAll('=', '');
    // 无 rg 参数、通过通用 /cenc 端点请求样本 2 中间一段 (offset + 7 .. offset + 28)
    final midStart = sample2Offset + 7;
    final midEnd = sample2Offset + 28;
    final cencReq = await client.getUrl(Uri.parse('http://127.0.0.1:${proxy.port}/cenc?u=$b64u&k=$keyHex'));
    cencReq.headers.set(HttpHeaders.rangeHeader, 'bytes=$midStart-$midEnd');
    final cencResp = await cencReq.close();
    final decryptedMid = (await cencResp.fold<BytesBuilder>(BytesBuilder(), (b, c) => b..add(c))).takeBytes();

    expect(cencResp.statusCode, 206);
    expect(utf8.decode(decryptedMid), utf8.decode(plain2.sublist(7, 29)));
    expect(upstreamSent, lessThan(2 * 1024 * 1024)); // 70 MiB 文件仅传输 < 2 MiB

    // 验证读取 moov 区域时加密标志位已被改写清除
    final moovReq = await client.getUrl(Uri.parse('http://127.0.0.1:${proxy.port}/cenc?u=$b64u&k=$keyHex'));
    moovReq.headers.set(HttpHeaders.rangeHeader, 'bytes=$moovStart-${totalBytes - 1}');
    final moovResp = await moovReq.close();
    final patchedMoov = (await moovResp.fold<BytesBuilder>(BytesBuilder(), (b, c) => b..add(c))).takeBytes();
    final ascii = String.fromCharCodes(patchedMoov);
    expect(ascii.contains('hev1'), isTrue);
    expect(ascii.contains('encv'), isFalse);
    expect(ascii.contains('sinf'), isFalse);
    expect(ascii.contains('senc'), isFalse);
  });

  test('支持 subsample (clearBytes + encBytes) 与 fMP4 (moof+mdat) 按 Range 切片解密', () async {
    final iv8 = Uint8List.fromList([3, 1, 4, 1, 5, 9, 2, 6]);
    final clearPart = utf8.encode('NAL_HDR_');
    final secretPart = utf8.encode('ENCRYPTED_BODY_PAYLOAD_123456');
    final encPart = _aesCtrEncrypt(key, iv8, Uint8List.fromList(secretPart));
    final sampleBytes = [...clearPart, ...encPart];

    final tenc = _box('tenc', [0, 0, 0, 0, 0, 0, 1, 8, ...List.filled(16, 0)]);
    final frma = _box('frma', utf8.encode('avc1'));
    final sinf = _box('sinf', [...frma, ..._box('schi', tenc)]);
    final encv = _box('encv', [...List.filled(78, 0), ...sinf]);
    final moov = _box('moov', _box('trak', _box('mdia', _box('minf', _box('stbl', _box('stsd', [0, 0, 0, 0, 0, 0, 0, 1, ...encv]))))));

    final tfhd = _box('tfhd', [0, 0, 0, 0, 0, 0, 0, 1]);
    final senc = _box('senc', [
      0, 0, 0, 2,
      ..._u32(1),
      ...iv8,
      ..._u16(1),
      ..._u16(clearPart.length),
      ..._u32(encPart.length),
    ]);
    final placeholderTrun = _box('trun', [0, 0, 2, 1, 0, 0, 0, 1, 0, 0, 0, 0, ..._u32(sampleBytes.length)]);
    final rawMoofLen = 8 + 8 + tfhd.length + placeholderTrun.length + senc.length;
    final dataOffset = rawMoofLen + 8;
    final trun = _box('trun', [0, 0, 2, 1, 0, 0, 0, 1, ..._u32(dataOffset), ..._u32(sampleBytes.length)]);
    final moof = _box('moof', _box('traf', [...tfhd, ...trun, ...senc]));
    final mdat = _box('mdat', sampleBytes);
    final mp4 = Uint8List.fromList([...moov, ...moof, ...mdat]);

    final plan = await Mp4CencPlan.buildFromByteSource(MemoryRangeByteSource(mp4));
    final sampleStart = moov.length + moof.length + 8;

    // 从密文段第 5 个字节开始切分窗口解密
    final winStart = sampleStart + clearPart.length + 5;
    final win = Uint8List.fromList(mp4.sublist(winStart));
    plan.decryptWindowInPlace(win, winStart, key);
    expect(utf8.decode(win), utf8.decode(secretPart.sublist(5)));
  });

  test('HikerCencProxyHandler 薄门面兼容及 416 / 后缀 Range 边界响应', () async {
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));
    final plain = Uint8List.fromList(utf8.encode('small_mp4_fallback_payload_ok'));
    upstream.listen((req) async {
      // 不支持 Range，走小文件兜底
      req.response.statusCode = HttpStatus.ok;
      req.response.contentLength = plain.length;
      req.response.add(plain);
      await req.response.close();
    });

    final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => proxy.close(force: true));
    final client = HttpClient();
    addTearDown(client.close);
    proxy.listen((req) => HikerCencProxyHandler.handleCencVideo(req, client));

    final b64u = base64Url.encode(utf8.encode('http://127.0.0.1:${upstream.port}/small.mp4')).replaceAll('=', '');

    final sufReq = await client.getUrl(Uri.parse('http://127.0.0.1:${proxy.port}/proxy?rg=r1&u=$b64u&k=$keyHex'));
    sufReq.headers.set(HttpHeaders.rangeHeader, 'bytes=-2');
    final sufResp = await sufReq.close();
    final sufBytes = (await sufResp.fold<BytesBuilder>(BytesBuilder(), (b, c) => b..add(c))).takeBytes();
    expect(sufResp.statusCode, 206);
    expect(utf8.decode(sufBytes), 'ok');

    final oobReq = await client.getUrl(Uri.parse('http://127.0.0.1:${proxy.port}/proxy?rg=r1&u=$b64u&k=$keyHex'));
    oobReq.headers.set(HttpHeaders.rangeHeader, 'bytes=99999-');
    final oobResp = await oobReq.close();
    await oobResp.drain<void>();
    expect(oobResp.statusCode, 416);
  });
}
