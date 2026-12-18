import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/browser/service/headless_webview_fetcher.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_storage_bridge.dart';
import 'package:deepcloud_mobile/core/network/http_client.dart';
import 'package:deepcloud_mobile/core/network/hybrid_cookie_bridge.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_embedded_webview.dart';
import 'package:deepcloud_mobile/presentation/components/webview/hiker_x5_bridge_script.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EmbeddedWebviewConfig 配置解析与安全策略测试', () {
    test('1. 解析 URL 内联请求头与 extra.headers/header 合并并构造 URLRequest', () {
      final cfg = EmbeddedWebviewConfig.fromRaw(
        rawUrl: 'https://video.example.com/play;get;utf-8;{Referer@https://origin.example.com/}',
        extra: {
          'headers': {'X-Token': 'abc123', 'Origin': 'https://origin.example.com'},
          'ua': 'pc',
        },
        isDesktopPlatformOverride: false,
      );

      expect(cfg.cleanUrl, 'https://video.example.com/play');
      expect(cfg.headers['Referer'], 'https://origin.example.com/');
      expect(cfg.headers['X-Token'], 'abc123');
      expect(cfg.defaultDesktopUa, isTrue);
      expect(cfg.resolveEffectiveUa(isDesktopUa: true), AppHttpClient.defaultDesktopUa);
      expect(cfg.resolveEffectiveUa(isDesktopUa: false), AppHttpClient.defaultUa);

      final req = cfg.buildInitialRequest();
      expect(req.url.toString(), 'https://video.example.com/play');
      expect(req.headers?['X-Token'], 'abc123');
    });

    test('2. 解析自定义 UA、mobile UA 与平台自适应回退', () {
      final custom = EmbeddedWebviewConfig.fromRaw(
        rawUrl: 'https://example.com',
        extra: {'User-Agent': 'MyCustomBrowser/2.0 (Macintosh; Intel Mac OS X)'},
      );
      expect(custom.defaultDesktopUa, isTrue);
      expect(custom.customUa, contains('MyCustomBrowser/2.0'));

      final mobile = EmbeddedWebviewConfig.fromRaw(
        rawUrl: 'https://example.com',
        extra: {'ua': 'mobile_ua'},
        isDesktopPlatformOverride: true,
      );
      expect(mobile.defaultDesktopUa, isFalse);
      expect(mobile.customUa, isNull);
    });

    test('3. 解析 blockRules（列表/逗号串/通配符）与 blockStaticAssets 拦截器并保证 Windows 安全', () {
      final cfg = EmbeddedWebviewConfig.fromRaw(
        rawUrl: 'https://example.com',
        extra: {
          'blockRules': '*.doubleclick.net*, ads.tracker.io',
          'blockStaticAssets': true,
        },
      );

      expect(cfg.blockRules, ['*.doubleclick.net*', 'ads.tracker.io']);
      final patterns = cfg.buildBlockUrlFilterPatterns();
      expect(patterns.length, 3);
      expect(patterns.first, contains(r'doubleclick\.net'));

      final blockers = cfg.buildContentBlockers();
      if (HeadlessWebViewFetcher.supportsContentBlockers) {
        expect(blockers.length, 3);
        expect(blockers.first.trigger.urlFilter, contains(r'doubleclick\.net'));
      } else {
        expect(blockers, isEmpty);
      }
    });

    test('4. 解析 jsLoadingInject（布尔提前注入与独立脚本）与 showToolbar / autoPlaySniffed', () {
      final earlyBool = EmbeddedWebviewConfig.fromRaw(
        rawUrl: 'https://example.com',
        extra: {
          'js': 'js:window.__boot = 1;',
          'jsLoadingInject': true,
          'showToolbar': false,
          'autoPlaySniffed': false,
        },
      );
      expect(earlyBool.onLoadStartJs, 'window.__boot = 1;');
      expect(earlyBool.onLoadStopJs, isNull);
      expect(earlyBool.showToolbar, isFalse);
      expect(earlyBool.autoPlaySniffed, isFalse);

      final separate = EmbeddedWebviewConfig.fromRaw(
        rawUrl: 'https://example.com',
        extra: {
          'jsLoadingInject': 'js:window.__early = true;',
          'js': 'window.__late = true;',
        },
      );
      expect(separate.onLoadStartJs, 'window.__early = true;');
      expect(separate.onLoadStopJs, 'window.__late = true;');
      expect(separate.showToolbar, isTrue);
      expect(separate.autoPlaySniffed, isTrue);
    });
  });

  group('SniffedMediaPool 广告过滤、解包与多流优选池测试', () {
    test('5. 过滤广告/探针流，解包嵌套播放壳，并自动将高分 HLS master 排至首位', () {
      final pool = SniffedMediaPool();

      expect(pool.record('https://cdn.doubleclick.net/ads/preroll.mp4'), isNull);
      expect(pool.record('https://probe.example.com/speedtest/blank.mp4'), isNull);
      expect(pool.isEmpty, isTrue);

      final mp4 = pool.record('https://cdn.example.com/video/movie.mp4');
      expect(mp4, 'https://cdn.example.com/video/movie.mp4');
      expect(pool.bestStream, mp4);

      const wrapped =
          'https://player.example.com/embed?url=https%3A%2F%2Fhls.example.com%2Flive%2Fmaster_1080p.m3u8';
      final unwrapped = pool.record(wrapped);
      expect(unwrapped, 'https://hls.example.com/live/master_1080p.m3u8');

      // 重复记录相同流应去重
      expect(pool.record('https://hls.example.com/live/master_1080p.m3u8'), isNull);
      expect(pool.length, 2);
      expect(pool.bestStream, 'https://hls.example.com/live/master_1080p.m3u8');
      expect(SniffedMediaPool.formatTag(pool.bestStream!), 'HLS');
      expect(SniffedMediaPool.shortLabel(pool.bestStream!), 'hls.example.com/…/master_1080p.m3u8');
    });
  });

  group('EmbeddedWebviewBridge 全量桥接、沙箱文件与去重 Cookie 同步测试', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('embedded_webview_bridge_test_');
      HikerStorageBridge.clearMemoryCache();
      HybridCookieBridge.instance.clear();
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      HikerStorageBridge.clearMemoryCache();
      HybridCookieBridge.instance.clear();
    });

    test('6. 注入脚本包含完整 fy_bridge_app/fba 扩展方法与 XHR/Fetch 嗅探钩子', () {
      final js = EmbeddedWebviewBridge.buildInjectionScript();
      for (final api in [
        'writeFile',
        'readFile',
        'fileExist',
        'deleteFile',
        'copy',
        'putMyVar',
        'getMyVar',
        'clearVar',
        'refreshX5WebView',
        'openMedia',
        '__dcEmbeddedSniffHook',
        'hikerBridgeSniffMedia',
      ]) {
        expect(js, contains(api), reason: '桥接脚本应包含 $api');
      }
    });

    test('7. 沙箱文件读写存在性检查与删除闭环（含路径穿透防护）', () async {
      final bridge = EmbeddedWebviewBridge(ruleTitle: 'WebviewSandboxRule');
      const virtualPath = 'hiker://files/../../escape_guard/webview_note.txt';

      expect(
        await bridge.sandboxedFileExists(virtualPath, ruleFilesDirectory: tempDir.path),
        isFalse,
      );

      final ok = await bridge.writeSandboxedFile(
        virtualPath,
        'hello-sandbox-webview',
        ruleFilesDirectory: tempDir.path,
      );
      expect(ok, isTrue);

      // 验证实际落盘在沙箱目录内，而非越界穿透
      final expectedFile = File(
        '${tempDir.path}${Platform.pathSeparator}escape_guard${Platform.pathSeparator}webview_note.txt',
      );
      expect(expectedFile.existsSync(), isTrue);
      expect(
        await bridge.readSandboxedFile(virtualPath, ruleFilesDirectory: tempDir.path),
        'hello-sandbox-webview',
      );
      expect(
        await bridge.sandboxedFileExists(virtualPath, ruleFilesDirectory: tempDir.path),
        isTrue,
      );

      await bridge.deleteSandboxedFile(virtualPath, ruleFilesDirectory: tempDir.path);
      expect(expectedFile.existsSync(), isFalse);
      expect(
        await bridge.readSandboxedFile(virtualPath, ruleFilesDirectory: tempDir.path),
        isEmpty,
      );
    });

    test('8. 作用域变量读写清除同步内存缓存与 SQLite，Cookie 同步具备变更去重守卫', () async {
      final bridge = EmbeddedWebviewBridge(ruleTitle: 'WebviewVarRule');
      const uniqueKey = 'wv_test_session_token_991';

      await bridge.putScopedVar(uniqueKey, 'tok_v1');
      expect(HikerStorageBridge.getMyVar(uniqueKey, '', 'WebviewVarRule'), 'tok_v1');
      expect(await bridge.getScopedVar(uniqueKey), 'tok_v1');

      await bridge.clearScopedVar(uniqueKey);
      expect(HikerStorageBridge.getMyVar(uniqueKey, '', 'WebviewVarRule'), isEmpty);
      expect(await bridge.getScopedVar(uniqueKey, 'fallback'), 'fallback');

      // Cookie 去重与全链路同步
      final first = await bridge.persistCookieSnapshot(
        host: 'auth.example.org',
        cookieStr: 'sid=alpha1; uid=42',
      );
      expect(first, isTrue);
      expect(
        HybridCookieBridge.instance.getMergedCookieForHost('auth.example.org'),
        contains('sid=alpha1'),
      );
      expect(await AppDatabase.instance.getVar('WebviewVarRule@cookie'), 'sid=alpha1; uid=42');

      // 相同 Cookie 不重复写库
      final dup = await bridge.persistCookieSnapshot(
        host: 'auth.example.org',
        cookieStr: 'sid=alpha1; uid=42',
      );
      expect(dup, isFalse);

      // 强制同步或 Cookie 变化时重新写入
      final forced = await bridge.persistCookieSnapshot(
        host: 'auth.example.org',
        cookieStr: 'sid=alpha1; uid=42',
        force: true,
      );
      expect(forced, isTrue);

      final changed = await bridge.persistCookieSnapshot(
        host: 'auth.example.org',
        cookieStr: 'sid=beta2; uid=42',
      );
      expect(changed, isTrue);
      expect(await AppDatabase.instance.getVar('auth.example.org@cookie'), 'sid=beta2; uid=42');
    });
  });

  group('EmbeddedWebviewChrome 零溢出工具栏、多流胶囊与中立别名测试', () {
    test('9. 中立别名 EmbeddedWebview 精确指向 HikerEmbeddedWebview', () {
      expect(EmbeddedWebview, equals(HikerEmbeddedWebview));
    });

    testWidgets('10. 极窄屏超长网址工具栏零溢出，且支持多流选源底板与主帧错误蒙层', (tester) async {
      String? playedStream;
      bool uaToggled = false;
      bool retried = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 280,
              height: 400,
              child: Column(
                children: [
                  EmbeddedWebviewToolbar(
                    pageTitle: '一个非常非常长的内嵌网页标题用于测试极端宽度下的裁剪保护',
                    currentUrl:
                        'https://very-long-subdomain.example-streaming-service.com/watch/episode/1234567890?token=abcdefg',
                    isLoading: true,
                    canGoBack: true,
                    canGoForward: false,
                    isDesktopUa: true,
                    hasSyncedCookie: true,
                    onBack: () {},
                    onForward: () {},
                    onReloadOrStop: () {},
                    onToggleUa: () => uaToggled = true,
                    onSyncCookie: () {},
                  ),
                  Expanded(
                    child: Stack(
                      children: [
                        EmbeddedWebviewErrorOverlay(
                          errorMessage: 'ERR_CONNECTION_TIMED_OUT',
                          failedUrl: 'https://example.com/video',
                          onRetry: () => retried = true,
                        ),
                        EmbeddedWebviewMediaCapsule(
                          streams: const [
                            'https://hls.example.com/master.m3u8',
                            'https://cdn.example.com/backup.mp4',
                          ],
                          onPlayStream: (u) => playedStream = u,
                          onDismiss: () {},
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('已嗅探 2 条流 (HLS)'), findsOneWidget);
      expect(find.text('选源'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.desktop_windows_rounded));
      expect(uaToggled, isTrue);

      await tester.tap(find.text('重新加载'));
      expect(retried, isTrue);

      await tester.tap(find.text('选源'));
      await tester.pumpAndSettle();
      expect(find.text('cdn.example.com/…/backup.mp4'), findsOneWidget);

      await tester.tap(find.text('cdn.example.com/…/backup.mp4'));
      await tester.pumpAndSettle();
      expect(playedStream, 'https://cdn.example.com/backup.mp4');
    });
  });

  group('HikerX5BridgeScript 页面 \$ 选择器防劫持测试', () {
    test('11. onLoadStop 重复注入 buildBridgeEnvironmentScript 不覆盖页面自定义 \$ 且保留 \$\$\$', () async {
      final bridgeScript = HikerX5BridgeScript.buildBridgeEnvironmentScript(
        'https://a22e4fb87dda7e9cf.app.workbuddy.host/?sharecode=N4GRCIDCL2',
      );
      const harness = r'''
const vm = require('vm');
const script = process.env.DC_BRIDGE_SCRIPT;
const dom = {
  play: { id: 'play', textContent: '▶', onclick: null },
  list: { id: 'list', classList: { added: [], add(c) { this.added.push(c); } } },
  clock: { id: 'clock', textContent: '' }
};
const sandbox = {
  console,
  URLSearchParams,
  document: { cookie: '', getElementById: (id) => dom[id] || null },
  location: { search: '?sharecode=N4GRCIDCL2' },
  addEventListener() {},
  btoa: (s) => Buffer.from(s, 'binary').toString('base64'),
  atob: (s) => Buffer.from(s, 'base64').toString('binary'),
  XMLHttpRequest: function() {}
};
sandbox.window = sandbox;
sandbox.globalThis = sandbox;
vm.createContext(sandbox);

// 1. 模拟 AT_DOCUMENT_START：页面尚未定义 $，应暴露 $ 与 $$$
vm.runInContext(script, sandbox);
const atStartDollarIsHiker = Boolean(sandbox.$ && sandbox.$.__isHikerDollar);
const atStartTripleWorks = sandbox.$$$('https://example.com').lazyRule(() => 'ok').toString().includes('@lazyRule=');

// 2. 模拟网页内联脚本定义 var $ = function(x){return document.getElementById(x)};
vm.runInContext('var $ = function(x){ return document.getElementById(x); };', sandbox);

// 3. 模拟 onLoadStop 再次注入 buildBridgeEnvironmentScript
vm.runInContext(script, sandbox);
const playEl = sandbox.$('play');
sandbox.$('list').classList.add('show');
sandbox.$('clock').textContent = '12:00:00';
const afterStopTripleWorks = sandbox.$$$('https://example.com').lazyRule(() => 'ok').toString().includes('@lazyRule=');

// 4. 模拟 extra.js 调用 eval(fba.getInternalJs())
vm.runInContext('new Function(fba.getInternalJs())();', sandbox);
const afterInternalJsPlayEl = sandbox.$('play');

console.log(JSON.stringify({
  atStartDollarIsHiker,
  atStartTripleWorks,
  preservedPlayId: playEl && playEl.id,
  listAdded: dom.list.classList.added,
  clockText: dom.clock.textContent,
  afterStopTripleWorks,
  afterInternalJsPlayId: afterInternalJsPlayEl && afterInternalJsPlayEl.id
}));
''';
      final res = await Process.run(
        'node',
        ['-e', harness],
        environment: {'DC_BRIDGE_SCRIPT': bridgeScript},
      );
      expect(res.exitCode, 0, reason: 'Node harness failed: ${res.stderr}');
      final data = jsonDecode((res.stdout as String).trim()) as Map<String, dynamic>;
      expect(data['atStartDollarIsHiker'], isTrue);
      expect(data['atStartTripleWorks'], isTrue);
      expect(data['preservedPlayId'], 'play');
      expect(data['listAdded'], ['show']);
      expect(data['clockText'], '12:00:00');
      expect(data['afterStopTripleWorks'], isTrue);
      expect(data['afterInternalJsPlayId'], 'play');
    });
  });
}
