import 'dart:io';

import 'package:flutter_js/flutter_js.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:deepcloud_mobile/core/engine/bridge/filesystem_path_resolver.dart';
import 'package:deepcloud_mobile/core/engine/bridge/sync_fetch_chunk_store.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_crypto_bridge.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_micro_kernel_script.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/module_loader/module_eval_guard_script.dart';
import 'package:deepcloud_mobile/core/engine/vfs/hiker_vfs.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_redirect_helper.dart';
import 'package:deepcloud_mobile/core/player/pipeline/media_source_pipeline.dart';

class _AppendInterceptor extends MediaSourceInterceptor {
  final String tag;
  final bool block;
  final List<String> trace;
  const _AppendInterceptor(this.tag, this.trace, {this.block = false});

  @override
  String get name => tag;

  @override
  Future<MediaSourceContext> transform(MediaSourceContext ctx) async {
    trace.add(tag);
    return ctx.copyWith(url: '${ctx.url}#$tag', blocked: block);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String readAsset(String rel) {
    for (final p in [rel, '../deepcloud-client/$rel']) {
      final f = File(p);
      if (f.existsSync()) return f.readAsStringSync();
    }
    throw StateError('Missing asset: $rel');
  }

  group('沙箱黄金兼容契约测试集 (Neutral Conformance Suite)', () {
    test('密码学与 Base64 契约：getCryptoJS 对象、MessageDigest.reset、android.util.Base64', () {
      final rt = getJavascriptRuntime(xhr: false);
      addTearDown(rt.dispose);
      rt.evaluate('var global = globalThis; var window = globalThis;');
      rt.evaluate(readAsset('assets/shims/crypto-js.js'));
      rt.evaluate(HikerMicroKernelScript.build());
      HikerCryptoBridge.registerChannels(rt);
      rt.evaluate(HikerCryptoBridge.getJsCryptoShim());

      final res = rt.evaluate('''
        (function() {
          var cjs = getCryptoJS();
          var md = java.security.MessageDigest.getInstance('SHA-256');
          md.update([9, 9]);
          md.reset();
          var h1 = Array.prototype.slice.call(md.digest([65, 66, 67]));
          var b64 = android.util.Base64.encodeToString([65, 66, 67], 2);
          var urlSafe = android.util.Base64.encodeToString([251, 255], 8 | 1);
          var dec = Array.prototype.slice.call(android.util.Base64.decode(b64, 0));
          return JSON.stringify({
            isObj: typeof cjs === 'object' && !!cjs.AES,
            hashLen: h1.length,
            b64: b64,
            urlSafe: urlSafe,
            dec: dec
          });
        })()
      ''');
      expect(res.isError, isFalse, reason: res.stringResult);
      expect(res.stringResult, contains('"isObj":true'));
      expect(res.stringResult, contains('"hashLen":32'));
      expect(res.stringResult, contains('"b64":"QUJD"'));
      expect(res.stringResult, contains('"urlSafe":"-_8"'));
      expect(res.stringResult, contains('"dec":[65,66,67]'));
    });

    test('模块守卫契约：\$ 双形态与导出函数静态成员保留', () {
      final rt = getJavascriptRuntime(xhr: false);
      addTearDown(rt.dispose);
      rt.evaluate('var global = globalThis; var window = globalThis;');
      rt.evaluate("global['\$'] = { exports: {}, extra: 42 };");
      rt.evaluate(ModuleEvalGuardScript.build());

      final res = rt.evaluate('''
        (function() {
          var okCallable = (typeof global['\$'] === 'function') && global['\$'].extra === 42;
          var targetFn = function() { return 'ok'; };
          targetFn.Data = { parseUTF8: function(s) { return 'u:' + s; } };
          var wrapped = function() { return targetFn.apply(this, arguments); };
          var keys = Object.getOwnPropertyNames(targetFn);
          for (var i = 0; i < keys.length; i++) {
            var k = keys[i];
            if (k === 'length' || k === 'name' || k === 'prototype') continue;
            wrapped[k] = targetFn[k];
          }
          return JSON.stringify({ okCallable: okCallable, dataFn: wrapped.Data.parseUTF8('x') });
        })()
      ''');
      expect(res.isError, isFalse, reason: res.stringResult);
      expect(res.stringResult, contains('"okCallable":true'));
      expect(res.stringResult, contains('"dataFn":"u:x"'));
    });

    test('SyncFetchChunkStore 超过 256 KiB 无损分块往返', () {
      final payload = '中A' * 160000;
      expect(SyncFetchChunkStore.needsChunking(payload), isTrue);
      final env = SyncFetchChunkStore.enqueue(payload);
      final token = env['token'] as String;
      expect(SyncFetchChunkStore.reassemble(token), payload);
      SyncFetchChunkStore.remove(token);
    });

    test('HikerVfs 挂载点识别与单层根目录解析（无双拼）', () {
      expect(HikerVfs.isAssetUri('hiker://assets/crypto-java.js'), isTrue);
      expect(HikerVfs.isFilesUri('hiker://files/a.json'), isTrue);
      expect(HikerVfs.isCacheUri('hiker://cache/tmp.ts'), isTrue);
      expect(HikerVfs.resolveAssetSync('https://example.com/a.js'), isNull);

      final prev = FilesystemPathResolver.persistentRootDirectory;
      addTearDown(() => FilesystemPathResolver.setPersistentRootDirectory(prev));
      final tmp = Directory.systemTemp.createTempSync('hiker_vfs_test_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      FilesystemPathResolver.setPersistentRootDirectory(tmp.path);
      expect(HikerVfs.filesRoot()?.path, tmp.path);
      expect(HikerVfs.cacheRoot()?.path, tmp.path);
    });

    test('LocalMediaProxy 安全响应头过滤', () {
      expect(LocalMediaProxyRedirectHelper.isSafeForwardResponseHeader('content-type', 'video/mp2t'), isTrue);
      expect(LocalMediaProxyRedirectHelper.isSafeForwardResponseHeader('content-disposition', 'attachment; filename="中文.mp4"'), isFalse);
      expect(LocalMediaProxyRedirectHelper.isSafeForwardResponseHeader('x-bad', 'val\r\ninjected'), isFalse);
    });

    test('MediaSourcePipeline 顺序执行、阻断与取消早退', () async {
      final trace = <String>[];
      final pipe = MediaSourcePipeline([
        _AppendInterceptor('step1', trace),
        _AppendInterceptor('step2', trace, block: true),
        _AppendInterceptor('step3', trace),
      ]);
      final out = await pipe.run(const MediaSourceContext(url: 'https://a/v.m3u8', headers: {}));
      expect(trace, ['step1', 'step2']);
      expect(out.blocked, isTrue);

      final trace2 = <String>[];
      var valid = true;
      final pipe2 = MediaSourcePipeline([
        _AppendInterceptor('first', trace2),
        _AppendInterceptor('second', trace2),
      ]);
      final out2 = await pipe2.run(
        const MediaSourceContext(url: 'https://a/v.m3u8', headers: {}),
        isStillValid: () {
          final ok = valid;
          valid = false;
          return ok;
        },
      );
      expect(trace2, ['first']);
      expect(out2.blocked, isTrue);
    });
  });
}
