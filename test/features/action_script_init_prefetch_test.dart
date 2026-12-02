import 'dart:async';
import 'dart:io';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/engine/js_engine/js_engine_sandbox_initializer.dart';
import 'package:deepcloud_mobile/core/engine/js_engine/js_engine_subpages.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_storage_bridge.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    HikerStorageBridge.clearMemoryCache();
  });

  test('resolveAndPrefetch skips network when prefetchUrl is false even for hung HTTP URL', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var hits = 0;
    final sub = server.listen((req) {
      hits++;
      // Intentionally leave request open to simulate hung upstream
    });

    try {
      final hungUrl = 'http://127.0.0.1:${server.port}/slow-page';
      final sw = Stopwatch()..start();
      final res = await JsEngineSandboxInitializer.resolveAndPrefetch(
        rule: HikerRule(
          id: 'prefetch_skip_test',
          title: 'PrefetchSkipTest',
          url: 'hiker://empty',
          colType: 'text_1',
        ),
        subpageRegistry: JsEngineSubpageRegistry(),
        currentUrl: hungUrl,
        page: 1,
        myCate: '',
        initialHtml: null,
        prefetchUrl: false,
      );
      sw.stop();

      expect(hits, 0);
      expect(res.preloadedHtml, isEmpty);
      expect(res.preloadedUrl, hungUrl);
      expect(sw.elapsedMilliseconds, lessThan(500));
    } finally {
      await sub.cancel();
      await server.close(force: true);
    }
  });

  test('resolveAndPrefetch bounds multi-hop slow fetch within prefetchWallTimeout', () async {
    final sw = Stopwatch()..start();
    final hungCompleter = Completer<String>();
    final res = await JsEngineSandboxInitializer.resolveAndPrefetch(
      rule: HikerRule(
        id: 'prefetch_wall_cap_test',
        title: 'PrefetchWallCapTest',
        url: 'https://slow.example.test/home',
        colType: 'text_1',
      ),
      subpageRegistry: JsEngineSubpageRegistry(),
      currentUrl: 'https://slow.example.test/list?p=1',
      page: 1,
      myCate: '',
      initialHtml: null,
      prefetchUrl: true,
      prefetchWallTimeout: const Duration(milliseconds: 120),
      prefetchFetcher: (_, __) => hungCompleter.future,
    );
    sw.stop();

    expect(res.preloadedHtml, isEmpty);
    expect(res.preloadedUrl, 'https://slow.example.test/list?p=1');
    expect(sw.elapsedMilliseconds, lessThan(1500));
  });

  test('HikerJsEngine lazyRule sandbox init with prefetchUrl=false ignores hung baseUrl', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var hits = 0;
    final sub = server.listen((req) {
      hits++;
    });

    final hungUrl = 'http://127.0.0.1:${server.port}/video/101';
    final parsed = HikerActionParser.parseScriptAction(
      '$hungUrl@lazyRule=.js:setResult([{title: "ok|" + MY_URL, url: "hiker://empty"}]);',
    );
    expect(parsed, isNotNull);

    final engine = HikerJsEngine(
      rule: HikerRule(
        id: 'lazy_no_prefetch_test',
        title: 'LazyNoPrefetchTest',
        url: 'hiker://empty',
        colType: 'text_1',
      ),
    );

    try {
      final sw = Stopwatch()..start();
      await engine.initSandbox(
        currentUrl: parsed!.baseUrl,
        page: 1,
        input: parsed.baseUrl,
        initialHtml: null,
        initialVariables: const {},
        prefetchUrl: false,
      );
      final items = await engine.executeCode('js:${parsed.executionCode}', fromAction: true);
      sw.stop();

      expect(hits, 0);
      expect(items, hasLength(1));
      expect(items.first.title, 'ok|$hungUrl');
      expect(sw.elapsedMilliseconds, lessThan(5000));
    } finally {
      await engine.close();
      await sub.cancel();
      await server.close(force: true);
    }
  });
}
