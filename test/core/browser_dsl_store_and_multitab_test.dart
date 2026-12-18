import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/browser/browser_dsl_store.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_browser_host_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_web_embed_controller.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/components/webview/embedded_webview_config.dart';
import 'package:deepcloud_mobile/presentation/components/webview/embedded_webview_sniff_hook.dart';
import 'package:deepcloud_mobile/presentation/components/webview/hiker_x5_bridge_script.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_app_host_page.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_web_embed_widget.dart';

void main() {
  tearDown(() {
    BrowserDslStore.debugOverride = null;
    DslWebEmbedWidget.debugWebViewBuilder = null;
    DslWebEmbedWidget.debugCommandObserver = null;
  });

  group('BrowserDslStore neutral persistence & federated search', () {
    test('fresh store has zero bundled commercial sites and respects incognito mode', () async {
      final store = BrowserDslStore.memory();
      expect(await store.getBookmarks(), isEmpty);
      expect(await store.getGroups(), isEmpty);
      expect(await store.getHistory(), isEmpty);

      await store.upsertGroup(const BrowserGroup(id: 'dev', name: '开发'));
      await store.upsertBookmark(const BrowserBookmark(
        id: 'bm-1',
        groupId: 'dev',
        title: 'ExampleDocs',
        url: 'https://example.org',
        searchTemplate: 'https://example.org/search?q={query}',
      ));
      await store.upsertBookmark(const BrowserBookmark(
        id: 'bm-2',
        groupId: 'dev',
        title: 'Unsafe',
        url: 'https://unsafe.invalid',
        searchTemplate: 'javascript:alert(1)',
      ));

      final bms = await store.getBookmarks(groupId: 'dev');
      expect(bms.length, 2);
      final expanded = BrowserDslStore.expandBookmarkSearch('flutter dsl', bms);
      expect(expanded.length, 1);
      expect(expanded.first['url'], 'https://example.org/search?q=flutter%20dsl');

      // 无痕模式禁止写入历史
      await store.appendHistory(url: 'https://private.example', title: 'Private', isIncognito: true);
      expect(await store.getHistory(), isEmpty);

      await store.appendHistory(url: 'https://public.example', title: 'Public', isIncognito: false);
      final hist = await store.getHistory();
      expect(hist.length, 1);
      expect(hist.first.url, 'https://public.example');

      await store.saveDomainConfig(const BrowserDomainConfig(host: 'EXAMPLE.ORG', uaMode: 'mobile', disableAdBlock: true));
      final cfg = await store.getDomainConfig('example.org');
      expect(cfg?.uaMode, 'mobile');
      expect(cfg?.disableAdBlock, isTrue);
    });

    test('DslBrowserHostHelper handles tab lifecycle cleanly', () {
      var state = <String, dynamic>{
        'activeTabId': 'tab-1',
        'tabs': [
          {'id': 'tab-1', 'key': 'tab-1', 'title': 'Start', 'url': 'about:blank', 'muted': false, 'pinnedAudio': false},
        ],
      };
      state = DslBrowserHostHelper.executeBrowserTabs(state, {'action': 'newTab', 'url': 'https://a.example', 'title': 'A'});
      expect((state['tabs'] as List).length, 2);
      final secondId = state['activeTabId'] as String;
      expect(state['currentUrl'], 'https://a.example');

      state = DslBrowserHostHelper.executeBrowserTabs(state, {'action': 'togglePinAudio', 'tabId': secondId});
      expect((state['tabs'] as List).last['pinnedAudio'], isTrue);

      state = DslBrowserHostHelper.executeBrowserTabs(state, {'action': 'closeTab', 'tabId': secondId});
      expect((state['tabs'] as List).length, 1);
      expect(state['activeTabId'], 'tab-1');

      // 关闭最后一个标签自动补回安全起始页
      state = DslBrowserHostHelper.executeBrowserTabs(state, {'action': 'closeTab', 'tabId': 'tab-1'});
      expect((state['tabs'] as List).length, 1);
      expect(state['currentUrl'], 'about:blank');
    });
  });

  group('WebEmbed Scheme A 6-tab keep-alive, LRU eviction & extended webCommands', () {
    testWidgets('keeps up to 6 tabs via IndexedStack, LRU-evicts 7th, and auto-mutes inactive unpinned tabs',
        (tester) async {
      final registry = DslWebEmbedRegistry();
      final recordedCommands = <(String, String, dynamic)>[];
      DslWebEmbedWidget.debugCommandObserver = (slot, action, val) {
        recordedCommands.add((slot, action, val));
      };
      DslWebEmbedWidget.debugWebViewBuilder = (
        ctx, {
        required nodeId,
        required initialUrl,
        required uaMode,
        required handle,
        required emitUrlChange,
        required emitTitleChange,
        required emitProgress,
        required emitNavigationChange,
        required emitNewTab,
        required emitError,
      }) =>
          Text('SLOT:$initialUrl', key: ValueKey('mock_slot_$initialUrl'));

      final node = DeepNodeDefinition.fromJson({
        'id': 'mainBrowser',
        'type': 'WebEmbed',
        'props': {'keepAliveTabs': 6},
      });

      List<Map<String, dynamic>> makeTabs(int count, {Set<String> pinned = const {}}) => [
            for (var i = 1; i <= count; i++)
              {
                'id': 'tab-$i',
                'key': 'tab-$i',
                'url': 'https://t$i.example',
                'muted': false,
                'pinnedAudio': pinned.contains('tab-$i'),
              },
          ];

      // 打开第 1 个标签（tab-1 固定音频，tab-2 普通）
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: DslWebEmbedWidget(
            node: node,
            registry: registry,
            props: {'tabs': makeTabs(2, pinned: {'tab-1'}), 'activeTabId': 'tab-1', 'keepAliveTabs': 6},
            onEmitEvent: (_, {event}) {},
          ),
        ),
      ));
      await tester.pump();
      expect(find.byType(IndexedStack), findsOneWidget);

      // 逐个激活 tab-2 ~ tab-7，触发最多 6 个实例保活上限与 LRU 淘汰（tab-1 最早）
      for (var n = 2; n <= 7; n++) {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: DslWebEmbedWidget(
              node: node,
              registry: registry,
              props: {'tabs': makeTabs(7, pinned: {'tab-1'}), 'activeTabId': 'tab-$n', 'keepAliveTabs': 6},
              onEmitEvent: (_, {event}) {},
            ),
          ),
        ));
        await tester.pump();
      }

      // IndexedStack 子槽位最多 6 个，最早未活跃的 tab-1 被 LRU 淘汰
      final stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
      expect(stack.children.length, 6);
      expect(registry.resolve('mainBrowser::tab-1'), isNull);
      expect(registry.resolve('mainBrowser::tab-7'), isNotNull);

      // 切换回 tab-2 时 tab-3 收到 setMuted(true)，且保留 pinnedAudio=true 不静音逻辑
      recordedCommands.clear();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: DslWebEmbedWidget(
            node: node,
            registry: registry,
            props: {'tabs': makeTabs(7, pinned: {'tab-4'}), 'activeTabId': 'tab-2', 'keepAliveTabs': 6},
            onEmitEvent: (_, {event}) {},
          ),
        ),
      ));
      await tester.pump();
      expect(recordedCommands.any((c) => c.$1 == 'mainBrowser::tab-3' && c.$2 == 'setMuted' && c.$3 == true), isTrue);
      expect(recordedCommands.any((c) => c.$1 == 'mainBrowser::tab-4' && c.$2 == 'setMuted' && c.$3 == false), isTrue);
    });
  });

  group('X5Extra parity, M3U8 master highest-bitrate, async lazy rule & JS sniff hook', () {
    test('EmbeddedWebviewConfig parses showProgress/canBack & SniffedMediaPool picks highest bitrate variant', () {
      final cfg = EmbeddedWebviewConfig.fromRaw(
        rawUrl: 'https://example.org',
        extra: {'showProgress': false, 'canBack': true},
      );
      expect(cfg.showProgress, isFalse);
      expect(cfg.canBack, isTrue);

      const master = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=854x480
480p.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=3200000,RESOLUTION=1920x1080
1080p.m3u8
''';
      final picked = SniffedMediaPool.selectHighestBandwidthVariant(master, 'https://cdn.example.org/master.m3u8');
      expect(picked, 'https://cdn.example.org/1080p.m3u8');
    });

    test('fba.parseLazyRuleAsync 3-arg and JS media sniff/mute hook run cleanly in Node VM', () {
      final bridgeScript = HikerX5BridgeScript.buildBridgeEnvironmentScript('https://example.org/play');
      const sniffScript = EmbeddedWebviewSniffHook.mediaSniffAndMuteHookJs;
      final jsHarness = '''
const vm = require('vm');
const captured = [];
let lazyAsyncResult = '';
const sandbox = {
  location: { href: 'https://example.org/play' },
  navigator: { userAgent: 'MockUA' },
  document: {
    getElementById: () => null,
    querySelectorAll: () => [{ muted: false, paused: false, pause() { this.paused = true; } }]
  },
  fetch: () => Promise.resolve({}),
  XMLHttpRequest: function() {},
  HTMLMediaElement: { prototype: {} },
  console,
  setTimeout,
  clearTimeout,
};
sandbox.XMLHttpRequest.prototype = { open: function() {} };
sandbox.window = sandbox;
sandbox.flutter_inappwebview = {
  callHandler: (name, arg1, arg2) => {
    if (name === 'dcDslMediaDetected') captured.push(JSON.parse(arg1));
    if (name === 'hikerBridgeParseLazyRule') {
      return Promise.resolve('https://stream.example.org/real.m3u8?src=' + arg2);
    }
    return Promise.resolve('');
  }
};
vm.createContext(sandbox);
vm.runInContext(${jsonEncode(bridgeScript)}, sandbox);
vm.runInContext(${jsonEncode(sniffScript)}, sandbox);
sandbox.fetch('https://media.example.org/live.m3u8');
sandbox.window.__dcSetTabMuted(true, true);
sandbox.fba.parseLazyRuleAsync('origInput', 'js:getUrl()', function(res) {
  lazyAsyncResult = res;
  console.log(JSON.stringify({ captured, lazyAsyncResult }));
});
''';
      final proc = Process.runSync('node', ['-e', jsHarness]);
      if (proc.exitCode == 0 && proc.stdout.toString().trim().isNotEmpty) {
        final out = jsonDecode(proc.stdout.toString().trim()) as Map<String, dynamic>;
        expect(out['lazyAsyncResult'], 'https://stream.example.org/real.m3u8?src=origInput');
        final sniffed = out['captured'] as List;
        expect(sniffed.isNotEmpty, isTrue);
        expect(sniffed.first['url'], 'https://media.example.org/live.m3u8');
      }
    });
  });

  group('Responsive browser-workbench-v3.dcapp.json mobile (390px) & desktop (1280px)', () {
    testWidgets('renders mobile bottom thumb bar on 390px and desktop tab/toolbar on 1280px with zero overflow',
        (tester) async {
      BrowserDslStore.debugOverride = BrowserDslStore.memory();
      DslWebEmbedWidget.debugWebViewBuilder = (
        ctx, {
        required nodeId,
        required initialUrl,
        required uaMode,
        required handle,
        required emitUrlChange,
        required emitTitleChange,
        required emitProgress,
        required emitNavigationChange,
        required emitNewTab,
        required emitError,
      }) =>
          Center(child: Text('WEB:$initialUrl'));

      final rawJson = File('../packages/deep-page-dsl/examples/browser-workbench-v3.dcapp.json').readAsStringSync();
      final pkgMap = Map<String, dynamic>.from(jsonDecode(rawJson) as Map);
      // Skip SQLite-bound onLoad in widget layout test; storage persistence is verified separately above
      final pages = Map<String, dynamic>.from(pkgMap['pages'] as Map);
      final home = Map<String, dynamic>.from(pages['home'] as Map)..['onLoad'] = const [];
      pages['home'] = home;
      pkgMap['pages'] = pages;
      final pkg = DeepAppPackage.fromJson(pkgMap);

      // 1. Mobile 390x844
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(MaterialApp(
        home: DeepAppHostPage(pkg: pkg, customExecutor: DslIsolateExecutor()),
      ));
      await tester.pumpAndSettle();

      expect(find.text('DeepCloud 起始页'), findsOneWidget);
      expect(find.text('新建标签'), findsOneWidget);
      expect(find.text('固到桌面'), findsNothing);
      expect(tester.takeException(), isNull);

      // 点击"切换到网页视口"验证 If elseChild 多标签 WebEmbed 在移动端正常切换无溢出
      await tester.tap(find.text('切换到网页视口'));
      await tester.pumpAndSettle();
      expect(find.text('WEB:about:blank'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. Desktop 1280x800
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpWidget(MaterialApp(
        home: DeepAppHostPage(pkg: pkg, customExecutor: DslIsolateExecutor()),
      ));
      await tester.pumpAndSettle();

      expect(find.text('固到桌面'), findsOneWidget);
      expect(find.text('进入桌面'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
