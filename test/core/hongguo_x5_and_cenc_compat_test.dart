import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pointycastle/export.dart';

import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/player/player_launch_guard.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_embedded_webview.dart';
import 'package:deepcloud_mobile/presentation/components/player/immersive_back_button.dart';
import 'package:deepcloud_mobile/presentation/components/webview/embedded_webview_actions_helper.dart';
import 'package:deepcloud_mobile/presentation/pages/comic_reader_page.dart';
import 'package:deepcloud_mobile/presentation/pages/subpage_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppDatabase.instance.setDatabaseForTesting(null);
    PlayerLaunchGuard.resetForTest();
  });

  group('红果短漫剧 QuickJS Java Shims 兼容性验证', () {
    test('Packages.javax.crypto.Cipher AES/CTR/NoPadding 5参数原地解密与 PointyCastle 完全一致', () async {
      final root = Directory.systemTemp.createTempSync('hg-aes-ctr-');
      final engine = HikerJsEngine(
        rule: HikerRule(id: 'hg_ctr', title: '红果CTR测试', url: 'hiker://empty'),
        ruleFilesDirectory: root.path,
      );
      addTearDown(() async {
        await engine.close();
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      await engine.initSandbox(currentUrl: 'hiker://empty', initialVariables: const {});

      // 构造 43 字节明文（跨 3 个 AES 块且非 16 字节对齐）并用 PointyCastle CTR 加密
      final key = Uint8List.fromList(List<int>.generate(16, (i) => (i * 13 + 7) & 0xff));
      final iv8 = Uint8List.fromList([0x12, 0x34, 0x56, 0x78, 0x9a, 0xbc, 0xde, 0xf0]);
      final iv16 = Uint8List(16)..setRange(0, 8, iv8);
      final plain = Uint8List.fromList(
        utf8.encode('Hongguo_CENC_AES_128_CTR_43_Bytes_Payload!#'),
      );
      expect(plain.length, 43);

      final cipherBytes = Uint8List(plain.length);
      CTRStreamCipher(AESEngine())
        ..init(true, ParametersWithIV(KeyParameter(key), iv16))
        ..processBytes(plain, 0, plain.length, cipherBytes, 0);

      // 模拟 MP4 mdat 样本缓冲：前后各有未加密保护字节（如 NALU 长度前缀）
      final wrapped = Uint8List(60);
      for (var i = 0; i < wrapped.length; i++) {
        wrapped[i] = 0xAA;
      }
      wrapped.setRange(7, 7 + cipherBytes.length, cipherBytes);
      final signedBuf = wrapped.map((b) => b >= 128 ? b - 256 : b).toList();
      final signedKey = key.map((b) => b >= 128 ? b - 256 : b).toList();
      final signedIv16 = iv16.map((b) => b >= 128 ? b - 256 : b).toList();

      final script = '''
        (function() {
          var Cipher = Packages.javax.crypto.Cipher;
          var SecretKeySpec = Packages.javax.crypto.spec.SecretKeySpec;
          var IvParameterSpec = Packages.javax.crypto.spec.IvParameterSpec;
          var cip = Cipher.getInstance("AES/CTR/NoPadding");
          var a = ${jsonEncode(signedBuf)};
          var k = ${jsonEncode(signedKey)};
          var iv = ${jsonEncode(signedIv16)};
          cip.init(Cipher.DECRYPT_MODE, new SecretKeySpec(k, "AES"), new IvParameterSpec(iv));
          var written = cip.update(a, 7, ${plain.length}, a, 7);
          var singleOut = cip.doFinal();
          var singleTest = Cipher.getInstance("AES/CTR/NoPadding");
          singleTest.init(Cipher.DECRYPT_MODE, new SecretKeySpec(k, "AES"), new IvParameterSpec(iv));
          var chunk = singleTest.update(${jsonEncode(signedBuf.sublist(7, 7 + plain.length))});
          return JSON.stringify({
            written: written,
            finalLen: singleOut ? singleOut.length : -1,
            inPlace: a,
            singleChunk: Array.prototype.slice.call(chunk)
          });
        })()
      ''';

      final res = engine.jsRuntime.evaluate(script);
      expect(res.isError, isFalse, reason: res.stringResult);
      final parsed = jsonDecode(res.stringResult) as Map<String, dynamic>;
      expect(parsed['written'], plain.length);
      expect(parsed['finalLen'], 0);

      final outBuf = (parsed['inPlace'] as List).cast<int>().map((v) => v & 0xff).toList();
      expect(outBuf.sublist(0, 7), List.filled(7, 0xAA));
      expect(outBuf.sublist(7, 7 + plain.length), plain);
      expect(outBuf.sublist(7 + plain.length), List.filled(60 - 7 - plain.length, 0xAA));

      final chunkOut = (parsed['singleChunk'] as List).cast<int>().map((v) => v & 0xff).toList();
      expect(chunkOut, plain);
    });

    test('java.io.File.createTempFile 与 FileOutputStream 满足 Windows file:/// URI 正则且字节无损', () async {
      final root = Directory.systemTemp.createTempSync('hg-temp-file-');
      final engine = HikerJsEngine(
        rule: HikerRule(id: 'hg_io', title: '红果IO测试', url: 'hiker://empty'),
        ruleFilesDirectory: root.path,
      );
      addTearDown(() async {
        await engine.close();
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      await engine.initSandbox(currentUrl: 'hiker://empty', initialVariables: const {});

      const script = '''
        (function() {
          var File = Packages.java.io.File;
          var FOS = Packages.java.io.FileOutputStream;
          var f = File.createTempFile('hongguo_v12_reclone_', '.mp4');
          f.deleteOnExit();
          var fos = new FOS(f);
          fos.write([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, -128, -1]);
          fos.close();
          var abs = String(f.getAbsolutePath());
          var uri = 'file://' + abs;
          return JSON.stringify({
            uri: uri,
            matchesWindowsUriRegex: /^file:\\/\\/\\/[^\\r\\n]+\$/.test(uri),
            exists: f.exists(),
            length: f.length()
          });
        })()
      ''';

      final res = engine.jsRuntime.evaluate(script);
      expect(res.isError, isFalse, reason: res.stringResult);
      final parsed = jsonDecode(res.stringResult) as Map<String, dynamic>;
      expect(parsed['matchesWindowsUriRegex'], isTrue, reason: '实际 URI: ${parsed['uri']}');
      expect(parsed['exists'], isTrue);
      expect(parsed['length'], 9);

      final uri = Uri.parse(parsed['uri'] as String);
      final writtenBytes = File.fromUri(uri).readAsBytesSync();
      expect(writtenBytes, [0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x80, 0xff]);
    });

    test('Packages.org.mozilla.javascript.Synchronizer 与 System.getProperties 正常执行', () async {
      final root = Directory.systemTemp.createTempSync('hg-sync-');
      final engine = HikerJsEngine(
        rule: HikerRule(id: 'hg_sync', title: '红果同步锁测试', url: 'hiker://empty'),
        ruleFilesDirectory: root.path,
      );
      addTearDown(() async {
        await engine.close();
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      await engine.initSandbox(currentUrl: 'hiker://empty', initialVariables: const {});

      final res = engine.jsRuntime.evaluate('''
        (function() {
          var lock = Packages.java.lang.System.getProperties();
          var fn = new Packages.org.mozilla.javascript.Synchronizer(function(a, b) {
            return a * 10 + b;
          }, lock);
          return fn(4, 2);
        })()
      ''');
      expect(res.isError, isFalse, reason: res.stringResult);
      expect(res.stringResult, '42');
    });

    test('Java 沙箱根目录默认可解析且 java.io.File 写后读出完全一致', () async {
      final root = Directory.systemTemp.createTempSync('hg-fis-fos-');
      final engine = HikerJsEngine(
        rule: HikerRule(id: 'hg_fis', title: '红果流测试', url: 'hiker://empty'),
        ruleFilesDirectory: root.path,
      );
      addTearDown(() async {
        await engine.close();
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      await engine.initSandbox(currentUrl: 'hiker://empty', initialVariables: const {});
      final targetPath = p.join(root.path, 'sample.mp4').replaceAll('\\', '/');
      final res = engine.jsRuntime.evaluate('''
        (function() {
          var File = Packages.java.io.File;
          var FOS = Packages.java.io.FileOutputStream;
          var FIS = Packages.java.io.FileInputStream;
          var dst = new File(${jsonEncode(targetPath)});
          var out = new FOS(dst);
          out.write([1, 2, 3, -5, -128]);
          out.close();
          var fis = new FIS(dst);
          var buf = new Array(5);
          var n = fis.read(buf);
          fis.close();
          return JSON.stringify({ n: n, buf: buf });
        })()
      ''');
      expect(res.isError, isFalse, reason: res.stringResult);
      final parsed = jsonDecode(res.stringResult) as Map<String, dynamic>;
      expect(parsed['n'], 5);
      expect(parsed['buf'], [1, 2, 3, -5, -128]);
    });

    test('ByteArrayInputStream / ByteArrayOutputStream / FileOutputStream 分块传输与 Base64 落盘字节无损', () async {
      final root = Directory.systemTemp.createTempSync('hg-chunk-io-');
      final engine = HikerJsEngine(
        rule: HikerRule(id: 'hg_chunk_io', title: '分块IO测试', url: 'hiker://empty'),
        ruleFilesDirectory: root.path,
      );
      addTearDown(() async {
        await engine.close();
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      await engine.initSandbox(currentUrl: 'hiker://empty', initialVariables: const {});
      final targetPath = p.join(root.path, 'chunked.bin').replaceAll('\\', '/');
      final expectedBytes = List<int>.generate(70000, (i) => (i * 37 + 11) & 0xff);
      final res = engine.jsRuntime.evaluate('''
        (function() {
          var BIS = Packages.java.io.ByteArrayInputStream;
          var BAOS = Packages.java.io.ByteArrayOutputStream;
          var FOS = Packages.java.io.FileOutputStream;
          var src = new Int8Array(70000);
          for (var i = 0; i < 70000; i++) src[i] = (i * 37 + 11) & 0xff;
          var bis = new BIS(src);
          var baos = new BAOS();
          var buf = new Int8Array(4096);
          var n;
          while ((n = bis.read(buf, 0, 4096)) > 0) baos.write(buf, 0, n);
          var merged = baos.toByteArray();
          var fos = new FOS(${jsonEncode(targetPath)});
          fos.write(merged, 0, 30000);
          fos.write(merged, 30000, merged.length - 30000);
          fos.flush();
          fos.close();
          return merged.length;
        })()
      ''');
      expect(res.isError, isFalse, reason: res.stringResult);
      expect(res.stringResult, '70000');
      expect(File(targetPath).readAsBytesSync(), expectedBytes);
    });
  });

  group('X5 Bridge 动作分流与子页面跳转测试', () {
    testWidgets('handleBridgePlayVideos 视频剧集(含 {"urls","danmu"}) 路由至 /player 而非音频舞台',
        (tester) async {
      RouteSettings? pushedSettings;
      await tester.pumpWidget(
        MaterialApp(
          onGenerateRoute: (settings) {
            if (settings.name == '/player') {
              pushedSettings = settings;
              return MaterialPageRoute<void>(
                settings: settings,
                builder: (_) => const Scaffold(body: Text('MOCK_VIDEO_PLAYER')),
              );
            }
            return null;
          },
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  EmbeddedWebviewActionsHelper.handleBridgePlayVideos(
                    ctx,
                    jsonEncode([
                      {
                        'title': '第1集',
                        'url': jsonEncode({
                          'urls': ['file:///D:/temp/hongguo_1.mp4'],
                          'danmu': 'hiker://files/cache/1.xml',
                        }),
                        'use': true,
                      },
                      {
                        'title': '第2集',
                        'url': 'hiker://empty@lazyRule=.js:input',
                        'use': false,
                      },
                    ]),
                    ruleTitle: '🍓红果短漫剧',
                  );
                },
                child: const Text('PLAY_VIDEO'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('PLAY_VIDEO'));
      await tester.pumpAndSettle();

      expect(pushedSettings?.name, '/player');
      final args = pushedSettings!.arguments as Map<String, dynamic>;
      expect(args['ruleTitle'], '🍓红果短漫剧');
      expect(args['initialEpisodeIndex'], 0);
      expect((args['episodes'] as List).length, 2);
      expect(find.text('MOCK_VIDEO_PLAYER'), findsOneWidget);
    });

    test('音频曲目列表被识别为音频舞台，纯视频 JSON/MP4 不会被误判为音频', () {
      expect(
        EmbeddedWebviewActionsHelper.isAudioPlaylistForTesting(
          [
            {'title': '纯音乐', 'url': 'https://cdn.example/1.flac', 'isMusic': true},
          ],
          ruleTitle: '🍓红果短漫剧',
        ),
        isTrue,
      );
      expect(
        EmbeddedWebviewActionsHelper.isAudioPlaylistForTesting(
          [
            {
              'title': '第1集',
              'url': '{"urls":["file:///tmp/v.mp4"],"danmu":"hiker://files/cache/a.xml"}',
              'use': true,
            },
          ],
          ruleTitle: '飞鸟轻音',
        ),
        isFalse,
      );
    });

    testWidgets('handleBridgeOpenSubpage 正确推入 SubpagePage 并保留父规则名与 inlineRule',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  EmbeddedWebviewActionsHelper.handleBridgeOpenSubpage(
                    ctx,
                    jsonEncode({
                      'title': '剧集详情页',
                      'url': 'hiker://empty#v12x5-detail',
                      'rule': '🍓红果短漫剧',
                      'col_type': 'x5_webview_single',
                      'findRule': 'js:setResult([]);',
                    }),
                    fallbackRuleTitle: '🍓红果短漫剧',
                  );
                },
                child: const Text('OPEN_SUB'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN_SUB'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final subpageFinder = find.byType(SubpagePage);
      expect(subpageFinder, findsOneWidget);
      final subpage = tester.widget<SubpagePage>(subpageFinder);
      expect(subpage.rule.title, '🍓红果短漫剧');
      expect(subpage.targetUrl, 'hiker://empty#v12x5-detail');
      expect(subpage.inlineRule, 'js:setResult([]);');
    });

    testWidgets('handleBridgeShowPic 解析 pics:// 多图协议并推入 ComicReaderPage', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  EmbeddedWebviewActionsHelper.handleBridgeShowPic(
                    ctx,
                    'pics://https://img.example/1.jpg&&https://img.example/2.jpg',
                    ruleTitle: '🍓红果短漫剧',
                  );
                },
                child: const Text('SHOW_PIC'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('SHOW_PIC'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final comicFinder = find.byType(ComicReaderPage);
      expect(comicFinder, findsOneWidget);
      final comic = tester.widget<ComicReaderPage>(comicFinder);
      expect(comic.comicTitle, '🍓红果短漫剧');
      expect(comic.images, [
        'https://img.example/1.jpg',
        'https://img.example/2.jpg',
      ]);
    });

    testWidgets('SubpagePage 桌面端沉浸式 x5_webview_single 渲染非重叠返回栏且点击可返回上一级',
        (tester) async {
      final prevOverride = DeviceProfile.overrideMode;
      DeviceProfile.overrideMode = FormFactorOverride.auto;
      addTearDown(() => DeviceProfile.overrideMode = prevOverride);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  Navigator.of(ctx).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SubpagePage(
                        rule: HikerRule(id: 'sub_back', title: '沉浸子页测试', url: 'hiker://empty'),
                        subpagePath: 'detail',
                        initialTitle: '废土黑作坊',
                        targetUrl: 'hiker://empty#gameTheme##immersiveTheme##noPre#',
                        initialItemsForTesting: [
                          RuleItem(
                            title: '',
                            url: 'hiker://empty',
                            colType: ArticleColType.x5WebviewSingle,
                            desc: 'float&&100%',
                          ),
                        ],
                      ),
                    ),
                  );
                },
                child: const Text('PUSH_IMMERSIVE_SUBPAGE'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('PUSH_IMMERSIVE_SUBPAGE'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(SubpagePage), findsOneWidget);
      final backBtn = find.descendant(
        of: find.byType(SubpagePage),
        matching: find.byType(ImmersiveBackButton),
      );
      expect(backBtn, findsOneWidget);
      final webview = find.descendant(
        of: find.byType(SubpagePage),
        matching: find.byType(HikerEmbeddedWebview),
      );
      expect(webview, findsOneWidget);

      // 确保返回按钮位于 WebView 区域上方（非 Stack 叠加），不被原生 Win32 HWND 遮挡
      final backBottom = tester.getBottomLeft(backBtn).dy;
      final webTop = tester.getTopLeft(webview).dy;
      expect(backBottom, lessThanOrEqualTo(webTop));

      await tester.tap(backBtn);
      await tester.pumpAndSettle();
      expect(find.byType(SubpagePage), findsNothing);
      expect(find.text('PUSH_IMMERSIVE_SUBPAGE'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 200));
    });
  });
}
