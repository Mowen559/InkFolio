import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/download/download_content_executor.dart';
import 'package:deepcloud_mobile/core/download/download_media_classifier.dart';
import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/core/engine/isolate/isolate_warm_pool.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/router/action/action_loading_overlay.dart';
import 'package:deepcloud_mobile/core/router/action/action_script_result_dispatcher.dart';
import 'package:deepcloud_mobile/core/router/action/comic_context_helper.dart';
import 'package:deepcloud_mobile/core/router/action_navigation_parser.dart';
import 'package:deepcloud_mobile/core/router/hiker_action.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/router/parser/navigation_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/comic_reader_page.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_inline_player_host.dart';
import 'package:deepcloud_mobile/presentation/pages/reader/comic_image_decryptor.dart';
import 'package:deepcloud_mobile/presentation/pages/reader/comic_image_view.dart';
import 'package:deepcloud_mobile/presentation/pages/reader/comic_network_image_view.dart';
import 'package:deepcloud_mobile/presentation/pages/reader/comic_reader_fullscreen_controller.dart';
import 'package:deepcloud_mobile/presentation/components/image/image_fallback_fetcher.dart';
import 'package:deepcloud_mobile/presentation/components/image/image_url_resolver.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('pics:// & @js= 图片解密协议解析与执行', () {
    test('splitPicsUrls 不误切 @js=() => { if (a && b) { ... } } 中的 && 且不分裂管道 ;',
        () {
      const pic1 =
          'https://newmwtuyuan27.cc/1_zb.webp?v=1@js=() => {\n  if (MY_URL && input) {\n    const a = "x&&y";\n    return input;\n  }\n}';
      const pic2 =
          'https://newmwtuyuan27.cc/2_zb.webp?v=2@js=() => {\n  return input;\n}';
      const full = 'pics://$pic1&&$pic2';

      final pipeline = HikerActionParser.splitActionPipeline(full);
      expect(pipeline, equals([full]));

      final nav1 = NavigationActionParser.parseNavigation(full);
      final nav2 = ActionNavigationParser.parseNavigation(full);
      expect(nav1.kind, equals(HikerNavKind.pics));
      expect(nav1.picUrls, equals([pic1, pic2]));
      expect(nav2.picUrls, equals([pic1, pic2]));
    });

    test('ComicImageDecryptor.splitImageAndJs 正确分离末尾 @Referer= 请求头', () {
      const raw =
          'https://cdn.example/img.webp?v=2@js=() => { return input; }@Referer=https://cdn.example/';
      final split = ComicImageDecryptor.splitImageAndJs(raw);
      expect(split, isNotNull);
      expect(
          split!.sourceUrl,
          equals(
              'https://cdn.example/img.webp?v=2@Referer=https://cdn.example/'));
      expect(split.jsCode, equals('() => { return input; }'));
    });

    test(
        'HikerJsEngine 执行 @js=() => { ... } 箭头函数并把 __b64__ 解码为 ByteArrayInputStream 与 MY_HEADERS',
        () async {
      final rule = HikerRule(
        id: 'yuedm_test',
        title: '阅动漫',
        url: 'https://example.com',
        findRule: '',
      );
      final plainBytes =
          Uint8List.fromList([0x52, 0x49, 0x46, 0x46, 0xAA, 0x55]);
      final encryptedBytes =
          Uint8List.fromList([for (final b in plainBytes) b ^ 0x37]);

      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(
        currentUrl: 'https://newmwtuyuan27.cc/1.webp',
        page: 1,
        input: '__b64__:${base64Encode(encryptedBytes)}',
        prefetchUrl: false,
      );

      final wrapper = ComicImageDecryptor.buildImageJsWrapper(
        r'''() => {
          const IOUtils = org.apache.commons.io.IOUtils;
          const bytes = IOUtils.toByteArray(input);
          const key = parseInt((MY_HEADERS['x-xor'] && MY_HEADERS['x-xor'][0]) || '0', 10);
          const out = new Uint8Array(bytes.length);
          for (let i = 0; i < bytes.length; i++) {
            out[i] = (bytes[i] & 0xff) ^ key;
          }
          return new java.io.ByteArrayInputStream(out);
        }''',
        responseHeaders: const {
          'x-xor': ['55'],
        },
      );

      final items = await engine.executeCode('js:$wrapper', fromAction: true);
      engine.dispose();

      expect(items, hasLength(1));
      final parsed = ComicImageDecryptor.parseDecryptedOutput(
        items.first.url ?? items.first.title,
      );
      expect(parsed.bytes, equals(plainBytes));
    });
  });

  group('漫画阅读器标题与子页面上下文透传', () {
    test(
        'ComicContextHelper.buildClickExtra 与 resolveReaderTitles 正确保留书名与话名并屏蔽 pics://',
        () {
      final chapters = [
        RuleItem(
          title: '第1话',
          url: "https://m.example/ch1@lazyRule=.js:'pics://https://a/1.webp'",
          colType: ArticleColType.text2,
        ),
        RuleItem(
          title: '第2话',
          url: "https://m.example/ch2@lazyRule=.js:'pics://https://a/2.webp'",
          colType: ArticleColType.text2,
        ),
      ];
      final extra = ComicContextHelper.buildClickExtra(
        item: chapters.first,
        seriesTitle: '<b>全职觉醒</b>',
        detailUrl: 'hiker://page/frameLoad?rule=阅动漫',
        frameItems: chapters,
      );
      expect(extra['__comicSeriesTitle'], equals('全职觉醒'));
      expect(extra['__comicEpisodeTitle'], equals('第1话'));
      expect(extra['__comicEpisodeIndex'], equals(0));
      expect((extra['__comicChapters'] as List).length, equals(2));

      final badResolvedItem = RuleItem(
        title: 'pics://https://newmwtuyuan27.cc/1.webp@js=() => {',
        url: 'pics://https://newmwtuyuan27.cc/1.webp',
      );
      final safeTitles = ComicContextHelper.resolveReaderTitles(
        badResolvedItem,
        HikerRule(
            id: 'yuedm', title: '阅动漫', url: 'hiker://empty', findRule: ''),
      );
      expect(safeTitles.comicTitle, equals('阅动漫'));
      expect(safeTitles.episodeTitle, equals('多图浏览'));
    });

    test(
        'ComicImageView.fetchAndDecryptBytes 限制并发 (<=2) 并结合 DownloadContentExecutor 离线解密 @image=.js:',
        () async {
      HttpOverrides.global = null;
      final plain = _buildWhiteBmpBytes(8, 8);
      final enc = Uint8List.fromList(plain.map((b) => b ^ 0x5A).toList());
      var inFlight = 0;
      var maxInFlight = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        inFlight++;
        if (inFlight > maxInFlight) maxInFlight = inFlight;
        await Future<void>.delayed(const Duration(milliseconds: 80));
        if (req.uri.path.contains('@')) {
          req.response.statusCode = 404;
        } else {
          req.response.statusCode = 200;
          req.response.add(enc);
        }
        inFlight--;
        await req.response.close();
      });
      final tmpDir = await Directory.systemTemp.createTemp('comic_album_dl_');
      final yuedm = _buildSyntheticYuedmRule();
      final urls = List.generate(
        6,
        (i) => i.isEven
            ? 'http://127.0.0.1:${server.port}/p$i.jpg@image=.js:(() => { const image = \$.require("image?rule=" + MY_TITLE); return image.imageDecrypt(); })'
            : 'http://127.0.0.1:${server.port}/p$i.webp@js=() => { const image = \$.require("hiker://page/image?rule=阅动漫"); return image.imageDecrypt(); }',
      );
      try {
        final results = await Future.wait(
          urls.map((u) =>
              ComicImageView.fetchAndDecryptBytes(rawImageUrl: u, rule: yuedm)),
        );
        for (final r in results) {
          expect(r, equals(plain));
        }
        expect(maxInFlight, lessThanOrEqualTo(2));

        final dlRes = await DownloadContentExecutor.executeImageAlbum(
          imageUrls: [urls.first, urls[1]],
          headers: const {},
          ruleTitle: '阅动漫',
          taskDir: tmpDir,
          dio: Dio(),
          cancelToken: CancelToken(),
          onProgress: (_, __) async {},
        );
        expect(dlRes.totalBytes, equals(plain.length * 2));
        expect(File('${tmpDir.path}/img_0000.jpg').readAsBytesSync(),
            equals(plain));
        expect(File('${tmpDir.path}/img_0001.webp').readAsBytesSync(),
            equals(plain));
      } finally {
        HikerIsolateWarmPool.instance.clear();
        await server.close(force: true);
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      }
    });

    testWidgets(
        'ActionScriptResultDispatcher 返回 pics:// 时阅读器显示漫画名与话名而非 pics:// 链接',
        (tester) async {
      const picUrl = 'pics:///tmp/comic_page_1.webp';
      final rule = HikerRule(
          id: 'yuedm', title: '阅动漫', url: 'hiker://empty', findRule: '');
      final tappedChapter = RuleItem(
        title: '第1话 觉醒之夜',
        url: 'https://m.example/c1@lazyRule=.js:""',
        colType: ArticleColType.text2,
        extra: const {
          '__comicSeriesTitle': '全职觉醒',
          '__comicEpisodeTitle': '第1话 觉醒之夜',
          '__comicEpisodeIndex': 0,
        },
      );
      final jsResultItem = RuleItem(
        title: picUrl,
        url: picUrl,
        colType: ArticleColType.text1,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  unawaited(
                    ActionScriptResultDispatcher.dispatch(
                      context: context,
                      jsResult: [jsResultItem],
                      rule: rule,
                      item: tappedChapter,
                      currentUrl: 'hiker://page/frameLoad?rule=阅动漫',
                      loading: ActionLoadingOverlay(),
                      didTriggerBack: false,
                      didTriggerRefresh: false,
                      hasUiActions: false,
                      invalidatePoolOnRefresh: false,
                      dispatchClick: HikerActionDispatcher.dispatchClick,
                      onVarChanged: (_, __) {},
                      onRefresh: () {},
                      onPlayVideo: (_, __) {},
                    ),
                  );
                },
                child: const Text('openComic'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('openComic'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(ComicReaderPage), findsOneWidget);
      final page = tester.widget<ComicReaderPage>(find.byType(ComicReaderPage));
      expect(page.comicTitle, equals('全职觉醒'));
      expect(page.episodeTitle, equals('第1话 觉醒之夜'));
      expect(page.images, hasLength(1));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    test('首页嵌套栈帧点击漫画章节保留书名与完整选集列表（含 text_1 与 pics://）', () {
      final rule = HikerRule(
          id: 'ydm', title: '阅动漫', url: 'https://manwauv.cc', findRule: '');
      final header = RuleItem(
          title: '选集列表', url: 'hiker://empty', colType: ArticleColType.text1);
      final ep1 = RuleItem(
        title: '第1话',
        url: 'https://manwauv.cc/ch/1@lazyRule=.js:"pics://https://cdn/1.webp"',
        colType: ArticleColType.text2,
      );
      final ep2 = RuleItem(
        title: '第2话',
        url: 'https://manwauv.cc/ch/2@lazyRule=.js:"pics://https://cdn/2.webp"',
        colType: ArticleColType.text2,
      );
      final ep3 = RuleItem(
        title: '第3话',
        url: 'pics://https://cdn/3.webp',
        colType: ArticleColType.text1,
      );
      final frame = PageFrame(
        sessionId: 'subpage_1',
        rule: rule,
        entry: 'subpage',
        targetUrl: 'hiker://page/frameLoad?rule=阅动漫',
        pageTitle: '全职觉醒',
        items: [header, ep1, ep2],
      );

      final prepared = ComicContextHelper.prepareFrameClickItem(
        item: ep1,
        topFrame: frame,
        resolvedSeriesTitle: HomeInlinePlayerHost.resolveSeriesTitle(frame),
        isFrameContext: true,
      );

      expect(prepared.extra['__comicSeriesTitle'], equals('全职觉醒'));
      expect(prepared.extra['__comicEpisodeTitle'], equals('第1话'));
      expect(prepared.extra['__comicEpisodeIndex'], equals(0));
      expect((prepared.extra['__comicChapters'] as List).length, equals(2));

      final resolvedTitles =
          ComicContextHelper.resolveReaderTitles(prepared, rule);
      expect(resolvedTitles.comicTitle, equals('全职觉醒'));
      expect(resolvedTitles.episodeTitle, equals('第1话'));

      expect(EpisodeCluster.isPlayableEpisode(ep3), isTrue);
      final text1List = [
        RuleItem(
            title: '选集',
            url: 'https://manwauv.cc/hdr',
            colType: ArticleColType.text1),
        ep3,
        RuleItem(
            title: '第4话',
            url: 'pics://https://cdn/4.webp',
            colType: ArticleColType.text1),
      ];
      final cluster = EpisodeCluster.buildPlayerPlaylist(text1List, ep3);
      expect(cluster.episodes, hasLength(2));
      expect(cluster.initialIndex, equals(0));
    });

    test(
        'HomeInlinePlayerHost 与 ComicContextHelper 过滤 "false"/"页面载入" 并提取 movie_1_vertical_pic_blur 漫画名',
        () {
      final rule = HikerRule(id: 'yuedm', title: '阅动漫', url: 'hiker://empty');
      final header = RuleItem(
        title: '‘‘’’<><font color="#FA7298">大奉打更人\n更新至 第100话\n玄幻·连载中',
        url: 'https://manwauv.cc/book/1',
        colType: ArticleColType.movie1VerticalPicBlur,
      );
      final ep1 = RuleItem(
        title: '第1话',
        url: 'https://manwauv.cc/chapter/1',
        colType: ArticleColType.text2,
      );
      final ep2 = RuleItem(
        title: '第2话',
        url: 'https://manwauv.cc/chapter/2',
        colType: ArticleColType.text2,
      );
      final frame = PageFrame(
        sessionId: 'subpage_2',
        rule: rule,
        targetUrl: 'hiker://page/frameLoad?rule=阅动漫',
        pageTitle: 'false',
        parentItem: RuleItem(title: '页面载入', url: 'hiker://page/frameLoad'),
        items: [header, ep1, ep2],
      );

      final resolvedTitle = HomeInlinePlayerHost.resolveSeriesTitle(frame);
      expect(resolvedTitle, equals('大奉打更人'));
      expect(
        ComicContextHelper.resolveSeriesTitle(
          ep2,
          RuleItem(title: '绘世TONY', url: 'hiker://page/creator'),
          resolvedTitle,
          '绘世TONY',
        ),
        equals('大奉打更人'),
      );

      final prepared = ComicContextHelper.prepareFrameClickItem(
        item: ep2,
        topFrame: frame,
        resolvedSeriesTitle: resolvedTitle,
        isFrameContext: true,
      );
      final titles = ComicContextHelper.resolveReaderTitles(prepared, rule);
      expect(titles.comicTitle, equals('大奉打更人'));
      expect(titles.episodeTitle, equals('第2话'));
      expect(prepared.extra['__comicEpisodeIndex'], equals(1));
      expect((prepared.extra['__comicChapters'] as List), hasLength(2));
    });

    test('解析 @image=.js: 协议与脚本切片、扩展名剥离（含 MY_TITLE 与无 hiker://page/ 前缀 require）',
        () {
      const pic1 =
          'https://tu.mhttu.cc/en_images/20254/0.jpg@image=.js:(() => {\n  const image = \$.require("image?rule=" + MY_TITLE);\n  if (MY_URL && input) return image.imageDecrypt();\n})';
      const pic2 =
          'https://tu.mhttu.cc/en_images/20254/1.png@image=.js:(() => input)';
      const full = 'pics://$pic1&&$pic2';

      expect(HikerActionParser.splitActionPipeline(full), equals([full]));
      expect(NavigationActionParser.parseNavigation(full).picUrls,
          equals([pic1, pic2]));
      expect(
        NavigationActionParser.splitPicsUrls(full.substring('pics://'.length)),
        equals([pic1, pic2]),
      );
      expect(
        DownloadMediaClassifier.pickExtension(
            url: pic1, mediaType: DownloadMediaType.image),
        equals('.jpg'),
      );

      final split = ComicImageDecryptor.splitImageAndJs(pic1);
      expect(split, isNotNull);
      expect(split!.sourceUrl,
          equals('https://tu.mhttu.cc/en_images/20254/0.jpg'));
      expect(split.jsCode.startsWith('(() => {'), isTrue);
    });

    testWidgets('ComicReaderPage 实况异步解密 @image=.js: 图片并绘制非黑像素与正确标题',
        (tester) async {
      HttpOverrides.global = null;
      tester.view.physicalSize = const Size(800, 480);
      tester.view.devicePixelRatio = 1.0;

      final plain = _buildWhiteBmpBytes(32, 32);
      final enc = Uint8List.fromList(plain.map((b) => b ^ 0x5A).toList());
      late HttpServer server;
      String? requestReferer;
      await tester.runAsync(() async {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((req) async {
          requestReferer = req.headers.value(HttpHeaders.refererHeader);
          req.response.statusCode = 200;
          req.response.add(enc);
          await req.response.close();
        });
      });

      final yuedm = _buildSyntheticYuedmRule();
      final url =
          'http://127.0.0.1:${server.port}/live_page.jpg@image=.js:(() => { const image = \$.require("image?rule=" + MY_TITLE); return image.imageDecrypt(); })';
      final decrypted = await tester.runAsync(
        () => ComicImageView.fetchAndDecryptBytes(
          rawImageUrl: url,
          rule: yuedm,
          fallbackReferer: 'hiker://page/frameLoad?rule=阅动漫',
        ),
      );
      expect(decrypted, equals(plain));
      expect(
        requestReferer == null ||
            requestReferer!.startsWith('http://') ||
            requestReferer!.startsWith('https://'),
        isTrue,
      );

      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: MaterialApp(
            home: ComicReaderPage(
              comicTitle: '剑尊归来',
              episodeTitle: '第2话',
              images: [url],
              episodes: const [
                {'title': '第1话', 'url': 'https://tu.mhttu.cc/1'},
                {'title': '第2话', 'url': 'https://tu.mhttu.cc/2'},
              ],
              initialEpisodeIndex: 1,
              rule: yuedm,
            ),
          ),
        ),
      );
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(Image), findsOneWidget);
      final bd = await tester.runAsync(() async {
        final boundary = boundaryKey.currentContext!.findRenderObject()
            as RenderRepaintBoundary;
        final img = await boundary.toImage(pixelRatio: 1.0);
        final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
        img.dispose();
        return data;
      });
      var nonDark = 0;
      for (var y = 80; y < 440; y += 20) {
        for (var x = 100; x < 700; x += 40) {
          final off = (y * 800 + x) * 4;
          if (bd!.getUint8(off) + bd.getUint8(off + 1) + bd.getUint8(off + 2) >
              120) nonDark++;
        }
      }
      expect(nonDark, greaterThan(50));
      final readerImage = tester.widget<Image>(find.byType(Image).first);
      expect(readerImage.fit, BoxFit.contain);
      expect(readerImage.width, double.infinity);
      await tester.tap(find.byType(ComicReaderPage));
      await tester.pump();
      expect(find.text('剑尊归来'), findsOneWidget);
      expect(find.text('第2话'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async {
        HikerIsolateWarmPool.instance.clear();
        await server.close(force: true);
      });
    });
  });

  group('漫画阅读器在线图片、全屏与完整图片适配', () {
    testWidgets('加密图片请求剥离章节元数据 Referer 并重试到无 Referer', (tester) async {
      final bytes = _buildWhiteBmpBytes(8, 8);
      late HttpServer server;
      final referers = <String?>[];
      await tester.runAsync(() async {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((request) async {
          referers.add(request.headers.value(HttpHeaders.refererHeader));
          if (referers.last != null) {
            request.response.statusCode = HttpStatus.forbidden;
          } else {
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType('image', 'bmp')
              ..add(bytes);
          }
          await request.response.close();
        });
      });

      const detailUrl =
          'https://manwauv.cc//book/434851#immersiveTheme#;GET;UTF-8;{User-Agent@Mozilla/5.0 (Linux;; Android 12;; Pixel 6)}';
      try {
        final fetched = await tester.runAsync(
          () => ComicImageView.fetchAndDecryptBytes(
            rawImageUrl: 'http://127.0.0.1:${server.port}/page.bmp',
            fallbackReferer: detailUrl,
          ),
        );

        expect(fetched, bytes);
        expect(referers.length, 5);
        expect(referers.first, 'https://manwauv.cc//book/434851');
        expect(referers.last, isNull);
      } finally {
        await tester.runAsync(() => server.close(force: true));
      }
    });

    testWidgets('普通网络图使用统一防盗链回退请求并完整显示原图', (tester) async {
      HikerImageFallbackFetcher.instance.clearCache();
      const pathProviderChannel =
          MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, (call) async {
        if (call.method == 'getTemporaryDirectory' ||
            call.method == 'getApplicationSupportDirectory') {
          return Directory.systemTemp.path;
        }
        return null;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, null));
      final bytes = _buildWhiteBmpBytes(16, 16);
      late HttpServer server;
      String? requestReferer;
      await tester.runAsync(() async {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((request) async {
          requestReferer = request.headers.value(HttpHeaders.refererHeader);
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType('image', 'bmp')
            ..add(bytes);
          await request.response.close();
        });
      });

      final url =
          'http://127.0.0.1:${server.port}/page.bmp@Referer=https://comic.example/';
      try {
        final parsed = HikerImageUrl.parse(url);
        final fetched = await tester.runAsync(
          () => HikerImageFallbackFetcher.instance.fetchBytes(
            parsed.url,
            parsed.headers,
            explicitReferer: parsed.hasExplicitReferer,
            explicitNoReferer: parsed.explicitNoReferer,
          ),
        );
        expect(fetched, bytes);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ComicImageView(imageUrl: url, fit: BoxFit.contain),
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await tester.pump();

        expect(find.byType(ComicNetworkImageView), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(requestReferer, 'https://comic.example/');
        final image = tester.widget<Image>(find.byType(Image).first);
        expect(image.fit, BoxFit.contain);
        expect(image.width, double.infinity);
      } finally {
        await tester.runAsync(() => server.close(force: true));
        HikerImageFallbackFetcher.instance.clearCache();
      }
    });

    testWidgets('全屏按钮切换桌面窗口并在阅读器退出时恢复', (tester) async {
      const channel = MethodChannel('deepcloud/window');
      var isFullscreen = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'isFullscreen') return isFullscreen;
        if (call.method == 'setFullscreen') {
          isFullscreen = (call.arguments as Map)['fullscreen'] as bool;
          return isFullscreen;
        }
        return null;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));

      final controller = ComicReaderFullscreenController();
      controller.initialize();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
              body: ComicReaderFullscreenButton(controller: controller)),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();

      expect(find.byTooltip('全屏观看'), findsOneWidget);
      await tester.tap(find.byTooltip('全屏观看'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(isFullscreen, isTrue);
      expect(find.byTooltip('退出全屏'), findsOneWidget);

      controller.restoreAndDispose();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      expect(isFullscreen, isFalse);
    });
  });
}

HikerRule _buildSyntheticYuedmRule() => HikerRule(
      id: 'yuedm',
      title: '阅动漫',
      url: 'hiker://empty',
      pages: jsonEncode([
        {
          'name': '解密',
          'path': 'image',
          'col_type': 'movie_3',
          'rule': r'''$.exports.imageDecrypt = function() {
      var javaImport = new JavaImporter();
      javaImport.importPackage(Packages.com.example.hikerview.utils);
      with(javaImport) {
        var bytes = FileUtil.toBytes(input), out = [];
        for (var i = 0; i < bytes.length; i++) out.push((bytes[i] ^ 0x5A) & 0xff);
        return FileUtil.toInputStream(out);
      }
    }''',
        }
      ]),
    );

Uint8List _buildWhiteBmpBytes(int width, int height) {
  final pixelSize = (((width * 3 + 3) ~/ 4) * 4) * height;
  final fileSize = 54 + pixelSize;
  final bd = ByteData(fileSize)
    ..setUint8(0, 0x42)
    ..setUint8(1, 0x4D)
    ..setUint32(2, fileSize, Endian.little)
    ..setUint32(10, 54, Endian.little)
    ..setUint32(14, 40, Endian.little)
    ..setInt32(18, width, Endian.little)
    ..setInt32(22, height, Endian.little)
    ..setUint16(26, 1, Endian.little)
    ..setUint16(28, 24, Endian.little)
    ..setUint32(34, pixelSize, Endian.little);
  return bd.buffer.asUint8List()..fillRange(54, fileSize, 0xFF);
}
