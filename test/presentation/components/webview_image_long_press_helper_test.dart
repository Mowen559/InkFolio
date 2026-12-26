import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/components/webview/webview_image_long_press_helper.dart';

// 1x1 透明 PNG
const String _kPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
const String _kPngDataUrl = 'data:image/png;base64,$_kPngBase64';

void main() {
  tearDown(() {
    WebviewImageLongPressHelper.debugAndroidSaveOverride = null;
  });

  group('extractImageUrl', () {
    test('提取合法 http/https/data 图片并拒绝非图片或非法协议', () {
      expect(
        WebviewImageLongPressHelper.extractImageUrl(
          InAppWebViewHitTestResult(
            type: InAppWebViewHitTestResultType.IMAGE_TYPE,
            extra: 'https://example.com/a.png',
          ),
        ),
        'https://example.com/a.png',
      );
      expect(
        WebviewImageLongPressHelper.extractImageUrl(
          InAppWebViewHitTestResult(
            type: InAppWebViewHitTestResultType.SRC_IMAGE_ANCHOR_TYPE,
            extra: 'http://example.com/b.jpg',
          ),
        ),
        'http://example.com/b.jpg',
      );
      expect(
        WebviewImageLongPressHelper.extractImageUrl(
          InAppWebViewHitTestResult(
            type: InAppWebViewHitTestResultType.IMAGE_TYPE,
            extra: _kPngDataUrl,
          ),
        ),
        _kPngDataUrl,
      );
      expect(
        WebviewImageLongPressHelper.extractImageUrl(
          InAppWebViewHitTestResult(
            type: InAppWebViewHitTestResultType.SRC_ANCHOR_TYPE,
            extra: 'https://example.com/page',
          ),
        ),
        isNull,
      );
      expect(
        WebviewImageLongPressHelper.extractImageUrl(
          InAppWebViewHitTestResult(
            type: InAppWebViewHitTestResultType.IMAGE_TYPE,
            extra: 'javascript:alert(1)',
          ),
        ),
        isNull,
      );
      expect(
        WebviewImageLongPressHelper.extractImageUrl(
          InAppWebViewHitTestResult(
            type: InAppWebViewHitTestResultType.IMAGE_TYPE,
            extra: '   ',
          ),
        ),
        isNull,
      );
    });
  });

  group('decodeDataImage', () {
    test('解析合法 PNG data URL 并拒绝非法内容', () {
      final decoded = WebviewImageLongPressHelper.decodeDataImage(_kPngDataUrl);
      expect(decoded, isNotNull);
      expect(decoded!.mimeType, 'image/png');
      expect(decoded.ext, 'png');
      expect(decoded.bytes, base64Decode(_kPngBase64));

      expect(WebviewImageLongPressHelper.decodeDataImage('data:text/plain;base64,abc='), isNull);
      expect(WebviewImageLongPressHelper.decodeDataImage('data:image/png;base64,***not-b64***'), isNull);
    });
  });

  group('downloadAndSaveImage', () {
    test('保存 Base64 data URL 至回退目录', () async {
      final tmpDir = await Directory.systemTemp.createTemp('dc_img_b64_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final res = await WebviewImageLongPressHelper.downloadAndSaveImage(
        _kPngDataUrl,
        fallbackDirOverride: tmpDir,
      );
      expect(res.ok, isTrue);
      final outDir = Directory('${tmpDir.path}${Platform.pathSeparator}Pictures${Platform.pathSeparator}墨海云笈');
      expect(await outDir.exists(), isTrue);
      final files = outDir.listSync().whereType<File>().toList();
      expect(files, hasLength(1));
      expect(files.single.path.endsWith('.png'), isTrue);
      expect(await files.single.readAsBytes(), base64Decode(_kPngBase64));
    });

    test('携带 UA/Referer/Cookie 下载网络 PNG 并走 Android MediaStore 钩子', () async {
      final pngBytes = base64Decode(_kPngBase64);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => server.close(force: true));

      String? gotUa;
      String? gotReferer;
      String? gotCookie;
      server.listen((req) async {
        if (req.uri.path == '/pic') {
          gotUa = req.headers.value(HttpHeaders.userAgentHeader);
          gotReferer = req.headers.value(HttpHeaders.refererHeader);
          gotCookie = req.headers.value(HttpHeaders.cookieHeader);
          req.response.headers.contentType = ContentType('image', 'png');
          req.response.add(pngBytes);
          await req.response.close();
          return;
        }
        if (req.uri.path == '/huge') {
          req.response.bufferOutput = false;
          req.response.headers.contentType = ContentType('image', 'jpeg');
          final chunk = Uint8List(1024 * 1024);
          for (var i = 0; i < 26; i++) {
            try {
              req.response.add(chunk);
              await req.response.flush();
            } catch (_) {
              break;
            }
          }
          try {
            await req.response.close();
          } catch (_) {}
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      Uint8List? savedBytes;
      String? savedName;
      String? savedMime;
      WebviewImageLongPressHelper.debugAndroidSaveOverride = (bytes, filename, mimeType) async {
        savedBytes = bytes;
        savedName = filename;
        savedMime = mimeType;
        return {'ok': true, 'path': 'Pictures/墨海云笈/$filename'};
      };

      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      try {
        final okRes = await WebviewImageLongPressHelper.downloadAndSaveImage(
          'http://127.0.0.1:${server.port}/pic',
          headers: const {
            'User-Agent': 'DeepCloudTestUA/1.0',
            'Referer': 'https://origin.example/',
            'Cookie': 'sid=abc',
          },
        );
        expect(okRes.ok, isTrue);
        expect(okRes.message, contains('Pictures/墨海云笈/'));
        expect(gotUa, 'DeepCloudTestUA/1.0');
        expect(gotReferer, 'https://origin.example/');
        expect(gotCookie, 'sid=abc');
        expect(savedMime, 'image/png');
        expect(savedName, endsWith('.png'));
        expect(savedBytes, pngBytes);

        final hugeRes = await WebviewImageLongPressHelper.downloadAndSaveImage(
          'http://127.0.0.1:${server.port}/huge',
        );
        expect(hugeRes.ok, isFalse);
        expect(hugeRes.message, contains('25MB'));
      } finally {
        HttpOverrides.global = prevOverrides;
      }
    });
  });

  group('setAsUserAvatar', () {
    test('拒绝不安全地址/data URL 并在未登录时提示登录', () async {
      final dataRes = await WebviewImageLongPressHelper.setAsUserAvatar(_kPngDataUrl);
      expect(dataRes.ok, isFalse);
      expect(dataRes.message, contains('http/https'));

      final jsRes = await WebviewImageLongPressHelper.setAsUserAvatar('javascript:alert(1)');
      expect(jsRes.ok, isFalse);

      final loginRes = await WebviewImageLongPressHelper.setAsUserAvatar('https://example.com/avatar.png');
      expect(loginRes.ok, isFalse);
      expect(loginRes.message, contains('登录'));
    });
  });

  group('showImageActionSheet', () {
    testWidgets('展示缩略图、完整链接、复制、保存、设为头像与查看原图操作项', (tester) async {
      const targetUrl = 'https://example.com/sample-image.png';
      String? copiedText;
      String? openedUrl;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => WebviewImageLongPressHelper.showImageActionSheet(
                  context,
                  imageUrl: targetUrl,
                  onOpenOriginal: (u) => openedUrl = u,
                ),
                child: const Text('打开面板'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开面板'));
      await tester.pumpAndSettle();

      expect(find.text('图片操作'), findsOneWidget);
      expect(find.byType(SelectableText), findsOneWidget);
      expect(find.text(targetUrl), findsOneWidget);
      expect(find.text('复制图片链接'), findsOneWidget);
      expect(find.text('保存图片'), findsOneWidget);
      expect(find.text('设为头像'), findsOneWidget);
      expect(find.text('查看原图'), findsOneWidget);

      await tester.tap(find.text('复制图片链接'));
      await tester.pumpAndSettle();
      expect(copiedText, targetUrl);
      expect(find.text('已复制图片链接'), findsOneWidget);

      // 再次打开并测试查看原图回调
      await tester.tap(find.text('打开面板'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看原图'));
      await tester.pumpAndSettle();
      expect(openedUrl, targetUrl);
    });
  });
}
