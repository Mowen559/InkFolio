import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/engine/js_engine/js_engine_runtime_factory.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_storage_bridge.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_state_views.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempSandboxDir;
  String? prevPersistentRoot;

  setUp(() async {
    prevPersistentRoot = EngineFileSystemBridge.persistentRootDirectory;
    tempSandboxDir = await Directory.systemTemp.createTemp('dc_sandbox_reg_');
    EngineFileSystemBridge.setPersistentRootDirectory(tempSandboxDir.path);
  });

  tearDown(() async {
    HikerStorageBridge.clearMemoryCache();
    EngineFileSystemBridge.setPersistentRootDirectory(prevPersistentRoot);
    if (tempSandboxDir.existsSync()) {
      await tempSandboxDir.delete(recursive: true);
    }
  });

  test('buildSafeRuleMap excludes source_json and native base64 handles huge + URL-safe payloads', () async {
    final hugeSourceJson = jsonEncode({'title': 'BigRule', 'blob': 'x' * 200000});
    final rule = HikerRule(
      id: 'lean_rule_test',
      title: 'LeanRuleTest',
      url: 'hiker://empty',
      colType: 'text_1',
      sourceJson: hugeSourceJson,
    );

    final safeMap = JsEngineRuntimeFactory.buildSafeRuleMap(rule);
    expect(safeMap.containsKey('source_json'), isFalse);
    expect(safeMap.containsKey('sourceJson'), isFalse);

    final engine = HikerJsEngine(rule: rule, ruleFilesDirectory: tempSandboxDir.path);
    await engine.initSandbox(currentUrl: rule.url, page: 1);

    final sw = Stopwatch()..start();
    final items = await engine.executeCode('''js:
      const hasSourceJson = ('source_json' in MY_RULE) || ('sourceJson' in MY_RULE);
      const large = '你好DeepCloud_' + 'A'.repeat(120000);
      const enc = base64Encode(large);
      const dec = base64Decode(enc);
      const urlSafeDec = base64Decode('eyJhIjoxfQ');
      const jsonRoundTrip = base64Decode(base64Encode('{"title":"测试JSON","n":1}'));
      const arrEnc = base64Encode(new Uint8Array([72, 105]));
      setResult([{
        title: [!hasSourceJson, dec === large, urlSafeDec, jsonRoundTrip === '{"title":"测试JSON","n":1}', arrEnc].join('|'),
        url: 'hiker://empty'
      }]);
    ''');
    sw.stop();

    expect(items, hasLength(1));
    expect(items.first.title, 'true|true|{"a":1}|true|SGk=');
    expect(sw.elapsedMilliseconds, lessThan(2000));
    await engine.close();
  });

  test('2-arg pd resolves relative links using sanitized MY_URL and MY_HOME', () async {
    final rule = HikerRule(
      id: 'pd_base_test',
      title: 'PdBaseTest',
      url: 'hiker://empty##https://portal.example.test/show/1.html',
      colType: 'text_1',
    );
    final engine = HikerJsEngine(rule: rule, ruleFilesDirectory: tempSandboxDir.path);
    await engine.initSandbox(
      currentUrl: 'hiker://empty##https://portal.example.test/show/1.html;GET;UTF-8;{User-Agent@Test}',
      page: 1,
    );

    final items = await engine.executeCode('''js:
      const row = '<li><a href="/vod/42.html">Ep</a><img src="cover/42.jpg"/></li>';
      const u1 = pd(row, 'a&&href');
      const u2 = pd(row, 'img&&src');
      const u3 = parseDom(row, 'a&&href', 'https://override.example.test/root/');
      setResult([{ title: [u1, u2, u3].join('|'), url: 'hiker://empty' }]);
    ''');
    expect(items, hasLength(1));
    expect(
      items.first.title,
      'https://portal.example.test/vod/42.html|https://portal.example.test/show/cover/42.jpg|https://override.example.test/vod/42.html',
    );
    await engine.close();
  });

  test('require resolves local .js subpage first and requireCache respects TTL with stale fallback', () async {
    const remoteUrl = 'https://offline.example.test/lib/demo_mod.js';
    final urlMd5 = md5.convert(utf8.encode(remoteUrl)).toString();
    final libsDir = Directory('${tempSandboxDir.path}${Platform.pathSeparator}libs')..createSync(recursive: true);
    File('${libsDir.path}${Platform.pathSeparator}$urlMd5.js')
        .writeAsStringSync(r'$.exports = { source: "local_cached_js" };');
    File('${libsDir.path}${Platform.pathSeparator}$urlMd5.json').writeAsStringSync(
      jsonEncode({'url': remoteUrl, 'version': 1, 'fetchedAt': DateTime.now().millisecondsSinceEpoch}),
    );

    var remoteFetchCalls = 0;
    final rule = HikerRule(
      id: 'local_first_mod_test',
      title: 'LocalFirstModTest',
      url: 'hiker://empty',
      colType: 'text_1',
      pages: jsonEncode([
        {'path': 'erji', 'name': 'erji', 'rule': r'$.exports = { kind: "local_subpage_erji" };'}
      ]),
    );
    final engine = HikerJsEngine(
      rule: rule,
      ruleFilesDirectory: tempSandboxDir.path,
      httpFetchSync: (req) {
        remoteFetchCalls++;
        return '<html>404: Not Found</html>';
      },
    );
    await engine.initSandbox(currentUrl: rule.url, page: 1);

    // 1. Fresh cache + bare .js subpage should hit locally with 0 network calls
    final freshItems = await engine.executeCode('''js:
      const sub = \$.require('erji.js');
      const mod = requireCache('$remoteUrl', 24);
      setResult([{ title: sub.kind + '|' + mod.source, url: 'hiker://empty' }]);
    ''');
    expect(freshItems.first.title, 'local_subpage_erji|local_cached_js');
    expect(remoteFetchCalls, 0);

    // 2. Expired TTL should attempt refresh, reject bad HTML, and fall back to stale local cache
    File('${libsDir.path}${Platform.pathSeparator}$urlMd5.json').writeAsStringSync(
      jsonEncode({'url': remoteUrl, 'version': 1, 'fetchedAt': 1000}),
    );
    await engine.initSandbox(currentUrl: rule.url, page: 1);
    final staleItems = await engine.executeCode('''js:
      const mod = requireCache('$remoteUrl', 1);
      setResult([{ title: mod.source, url: 'hiker://empty' }]);
    ''');
    expect(staleItems.first.title, 'local_cached_js');
    expect(remoteFetchCalls, greaterThanOrEqualTo(1));
    await engine.close();
  });

  testWidgets('HomeStateViews.buildRefreshingBanner renders default loading status text', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => HomeStateViews.buildRefreshingBanner(context),
          ),
        ),
      ),
    );
    expect(find.text('加载中...'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });
}
