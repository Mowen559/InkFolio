import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/player/pipeline/media_pipeline_compiler.dart';
import 'package:deepcloud_mobile/core/player/pipeline/media_pipeline_service.dart';
import 'package:deepcloud_mobile/core/player/pipeline/media_stream_transformers.dart';
import 'package:deepcloud_mobile/core/player/pipeline/media_transform_plan.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';

Uint8List _encryptAesCtr(Uint8List plain, Uint8List key, Uint8List iv) {
  final c = CTRStreamCipher(AESEngine())
    ..init(true, ParametersWithIV(KeyParameter(key), iv));
  return c.process(plain);
}

Uint8List _encryptAesCbcPkcs7(Uint8List plain, Uint8List key, Uint8List iv) {
  final padLen = 16 - (plain.length % 16);
  final padded = Uint8List(plain.length + padLen)
    ..setAll(0, plain)
    ..fillRange(plain.length, plain.length + padLen, padLen);
  final c = CBCBlockCipher(AESEngine())
    ..init(true, ParametersWithIV(KeyParameter(key), iv));
  final out = Uint8List(padded.length);
  for (var i = 0; i < padded.length; i += 16) {
    c.processBlock(padded, i, out, i);
  }
  return out;
}

Stream<Uint8List> _chunked(Uint8List data, int chunkSize) async* {
  for (var i = 0; i < data.length; i += chunkSize) {
    final end = (i + chunkSize < data.length) ? i + chunkSize : data.length;
    yield Uint8List.sublistView(data, i, end);
  }
}

Future<Uint8List> _collect(Stream<Uint8List> stream) async {
  final b = BytesBuilder(copy: false);
  await for (final c in stream) {
    b.add(c);
  }
  return b.takeBytes();
}

void main() {
  final key = Uint8List.fromList(List.generate(16, (i) => i + 1));
  final iv = Uint8List.fromList(List.generate(16, (i) => 0xA0 + i));
  final keyHex = key.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  final ivHex = iv.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  setUp(() {
    MediaPipelineCompiler.instance.clearCache();
    MediaPipelineCompiler.instance.evaluatorOverride = null;
    MediaPipelineCompiler.instance.slotLookupOverride = null;
    MediaPipelineBindingStore.instance.clear();
  });

  group('MediaStreamTransformers 纯流式算子', () {
    test('SkipPrefix 支持分块跳过与 Range 偏移改写', () async {
      final raw = Uint8List.fromList(utf8.encode('FAKEHEAD__REAL_VIDEO_DATA'));
      final out = await _collect(
        _chunked(raw, 4).transform(const SkipPrefixTransformer(10)),
      );
      expect(utf8.decode(out), 'REAL_VIDEO_DATA');
      expect(MediaStreamTransformers.rewriteRangeForSkip('bytes=0-99', 10), 'bytes=10-109');
      expect(MediaStreamTransformers.rewriteRangeForSkip('bytes=5-', 10), 'bytes=15-');
    });

    test('SyncAlign 剥离前置伪装字节并对齐 MPEG-TS 0x47', () async {
      final fakeHeader = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      final tsPayload = Uint8List(188 * 4);
      for (var p = 0; p < 4; p++) {
        tsPayload[p * 188] = 0x47;
        tsPayload[p * 188 + 1] = p;
      }
      final combined = Uint8List(fakeHeader.length + tsPayload.length)
        ..setAll(0, fakeHeader)
        ..setAll(fakeHeader.length, tsPayload);
      final out = await _collect(
        _chunked(combined, 100).transform(const SyncAlignTransformer()),
      );
      expect(out.length, tsPayload.length);
      expect(out[0], 0x47);
      expect(out[188], 0x47);
    });

    test('AesCtr 支持任意非对齐字节偏移 Range 解密', () async {
      final plain = Uint8List.fromList(List.generate(200, (i) => (i * 7) & 0xFF));
      final cipher = _encryptAesCtr(plain, key, iv);
      // 从非 16 字节对齐偏移 37 开始分片解密
      final slice = Uint8List.sublistView(cipher, 37, 151);
      final out = await _collect(
        _chunked(slice, 13).transform(AesCtrStreamTransformer(key: key, iv: iv, startOffset: 37)),
      );
      expect(out, Uint8List.sublistView(plain, 37, 151));
    });

    test('AesCbc 小分片流式解密与 PKCS7 去填充', () async {
      final plain = Uint8List.fromList(utf8.encode('Hello Streaming AES-CBC World! 12345'));
      final cipher = _encryptAesCbcPkcs7(plain, key, iv);
      final out = await _collect(
        _chunked(cipher, 7).transform(AesCbcStreamTransformer(key: key, iv: iv, pkcs7Pad: true)),
      );
      expect(out, plain);
    });

    test('Xor 支持偏移相位循环异或', () async {
      final mask = Uint8List.fromList([0x5A, 0xC3, 0x11]);
      final plain = Uint8List.fromList(utf8.encode('ABCDEFGHIJKLMN'));
      final enc = Uint8List.fromList(
        List.generate(plain.length, (i) => plain[i] ^ mask[i % mask.length]),
      );
      final slice = Uint8List.sublistView(enc, 5, 12);
      final out = await _collect(
        _chunked(slice, 2).transform(XorStreamTransformer(mask: mask, startOffset: 5)),
      );
      expect(out, Uint8List.sublistView(plain, 5, 12));
    });
  });

  group('MediaPipelineCompiler & MediaPipelineService 契约', () {
    test('无显式绑定时 O(1) 返回 null；老规则静态绑定生效且仅编译一次', () async {
      expect(
        await MediaPipelineService.resolvePlan(targetUrl: 'https://cdn.example.com/a.mp4'),
        isNull,
      );

      var evalCount = 0;
      MediaPipelineCompiler.instance.slotLookupOverride = (id) => id == 'my-ctr'
          ? const ContributedSlotDescriptor(
              id: 'my-ctr',
              providerId: 'ext',
              slot: 'media.pipeline.segment',
              label: 'CTR',
              target: {'entry': 'return {};'},
            )
          : null;
      MediaPipelineCompiler.instance.evaluatorOverride = ({required slot, required context}) async {
        evalCount++;
        return jsonEncode({
          'handled': true,
          'cipher': 'aes-128-ctr',
          'keyHex': keyHex,
          'ivHex': ivHex,
          'contentType': 'video/mp2t',
        });
      };

      MediaPipelineBindingStore.instance.bindRule('老影视规则', 'my-ctr');
      final p1 = await MediaPipelineService.resolvePlan(
        targetUrl: 'https://cdn.example.com/s1/seg1.bin',
        ruleTitle: '老影视规则',
      );
      final p2 = await MediaPipelineService.resolvePlan(
        targetUrl: 'https://cdn.example.com/s1/seg2.bin',
        ruleTitle: '老影视规则',
      );
      expect(p1, isNotNull);
      expect(p2, isNotNull);
      expect(p1!.supportsRandomAccess, isTrue);
      expect(evalCount, 1);
    });

    test('未安装插槽静默 fail-open；连续 3 次失败触发熔断冷却', () async {
      expect(
        await MediaPipelineCompiler.instance.resolvePlan(
          slotId: 'missing-slot',
          targetUrl: 'https://cdn.example.com/a.bin',
        ),
        isNull,
      );

      MediaPipelineCompiler.instance.slotLookupOverride = (_) => const ContributedSlotDescriptor(
            id: 'bad',
            providerId: 'ext',
            slot: 'media.pipeline.segment',
            target: {'entry': 'throw new Error("boom")'},
          );
      MediaPipelineCompiler.instance.evaluatorOverride = ({required slot, required context}) async {
        return '{"handled":true,"stripPrefixBytes":999999}';
      };

      for (var i = 0; i < 3; i++) {
        expect(
          await MediaPipelineCompiler.instance.resolvePlan(
            slotId: 'bad',
            targetUrl: 'https://cdn.example.com/x/$i.bin',
          ),
          isNull,
        );
      }
      expect(MediaPipelineCompiler.instance.isCoolingDown('bad'), isTrue);
    });

    test('非随机访问 AesCbc 强制剥离上游 Range 并向客户端返 200（无 Accept-Ranges）', () async {
      final plan = MediaTransformPlan.tryParseJson('cbc', {
        'cipher': 'aes-128-cbc',
        'keyHex': keyHex,
        'ivHex': ivHex,
        'contentType': 'video/mp2t',
      })!;
      expect(plan.supportsRandomAccess, isFalse);
      expect(MediaPipelineService.computeUpstreamRange(plan, 'bytes=100-200'), isNull);

      final plain = Uint8List.fromList(utf8.encode('EndToEnd-CBC-Stream-Payload-OK!'));
      final enc = _encryptAesCbcPkcs7(plain, key, iv);

      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await upstream.close(force: true);
        await proxy.close(force: true);
      });

      upstream.listen((req) async {
        req.response.statusCode = HttpStatus.ok;
        req.response.add(enc);
        await req.response.close();
      });

      proxy.listen((clientReq) async {
        final cli = HttpClient();
        try {
          final r = await cli.getUrl(Uri.parse('http://${upstream.address.address}:${upstream.port}/seg'));
          final upRes = await r.close();
          await MediaPipelineService.pipeHttpResponse(
            upstream: upRes,
            clientReq: clientReq,
            plan: plan,
            clientRange: clientReq.headers.value(HttpHeaders.rangeHeader),
          );
        } catch (e) {
          clientReq.response.statusCode = HttpStatus.internalServerError;
          clientReq.response.write('$e');
          await clientReq.response.close();
        } finally {
          cli.close(force: true);
        }
      });

      final cli = HttpClient();
      try {
        final req = await cli.getUrl(Uri.parse('http://${proxy.address.address}:${proxy.port}/p'));
        req.headers.set(HttpHeaders.rangeHeader, 'bytes=5-20');
        final resp = await req.close();
        final bytes = await resp.fold<List<int>>([], (a, c) => a..addAll(c));
        expect(resp.statusCode, HttpStatus.ok);
        expect(resp.headers.value(HttpHeaders.acceptRangesHeader), isNull);
        expect(resp.headers.value(HttpHeaders.contentTypeHeader), 'video/mp2t');
        expect(bytes, plain);
      } finally {
        cli.close(force: true);
      }
    });
  });
}
