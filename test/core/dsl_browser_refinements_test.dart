import 'package:deepcloud_mobile/core/browser/browser_dsl_store.dart';
import 'package:deepcloud_mobile/core/browser/hiker_ad_blocker.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_browser_host_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_web_embed_controller.dart';
import 'package:deepcloud_mobile/presentation/components/webview/embedded_webview_config.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_web_embed_bridge_wiring.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeWebHandle extends DslWebEmbedHandle {
  final List<String> loadedUrls = [];
  @override
  Future<void> goBack() async {}
  @override
  Future<void> goForward() async {}
  @override
  Future<void> loadUrl(String url, {Map<String, String>? headers}) async {
    loadedUrls.add(url);
  }
  @override
  Future<void> reload() async {}
  @override
  Future<void> setUa(String ua) async {}
  @override
  Future<void> stopLoading() async {}
}

void main() {
  test('DslWebEmbedRegistry replays queued loadUrl when handle mounts later', () async {
    final registry = DslWebEmbedRegistry();
    final res = await registry.dispatchCommand({
      'target': 'mainBrowser',
      'command': 'loadUrl',
      'url': 'https://example.org/search?q=dsl',
    });
    expect(res.ok, isTrue);

    final handle = _FakeWebHandle();
    registry.register('mainBrowser', handle);
    await Future<void>.delayed(Duration.zero);
    expect(handle.loadedUrls, ['https://example.org/search?q=dsl']);
  });

  test('BrowserBookmark accepts group alias and supports toggleBookmark & deleteHistoryItem', () async {
    final store = BrowserDslStore.memory();
    final bm = BrowserBookmark.fromMap({'id': 'b1', 'group': '工具', 'title': 'Demo', 'url': 'https://example.com'});
    expect(bm.groupId, '工具');

    final added = await DslBrowserHostHelper.executeBrowserStore(
      {'action': 'toggleBookmark', 'url': 'https://example.com', 'title': 'Demo', 'group': '工具'},
      store: store,
    );
    expect(added, isTrue);
    expect((await store.getBookmarks()).length, 1);

    await DslBrowserHostHelper.executeBrowserStore(
      {'action': 'toggleBookmark', 'url': 'https://example.com'},
      store: store,
    );
    expect(await store.getBookmarks(), isEmpty);

    await store.appendHistory(url: 'https://h1.example', title: 'H1');
    final first = (await store.getHistory()).first;
    await DslBrowserHostHelper.executeBrowserStore(
      {'action': 'deleteHistoryItem', 'id': first.id},
      store: store,
    );
    expect(await store.getHistory(), isEmpty);
  });

  test('DslWebEmbedBridgeWiring blank page check and Referer headers', () {
    expect(DslWebEmbedBridgeWiring.isBlankPage(''), isTrue);
    expect(DslWebEmbedBridgeWiring.isBlankPage('about:blank'), isTrue);
    expect(DslWebEmbedBridgeWiring.isBlankPage('https://example.org'), isFalse);
    expect(DslWebEmbedBridgeWiring.mediaHeadersForPage('https://video.example/p/1'), {'Referer': 'https://video.example/p/1'});
    expect(DslWebEmbedBridgeWiring.mediaHeadersForPage('about:blank'), isEmpty);
  });

  test('Mobile browser policy disables blocking intercept when unused, avoids expensive HC, and resolves auto UA', () {
    expect(
      DslWebEmbedBridgeWiring.shouldUseHybridComposition(isAndroidOverride: true),
      isFalse,
    );
    expect(
      DslWebEmbedBridgeWiring.shouldUseHybridComposition(isAndroidOverride: false),
      isTrue,
    );
    expect(
      DslWebEmbedBridgeWiring.shouldUseInterceptRequest(
        lightweight: true,
        hasMediaListener: false,
        hasAdBlockRules: false,
        isWindowsOverride: false,
      ),
      isFalse,
    );
    expect(
      DslWebEmbedBridgeWiring.shouldUseInterceptRequest(
        lightweight: true,
        hasMediaListener: true,
        hasAdBlockRules: false,
        isWindowsOverride: false,
      ),
      isTrue,
    );
    expect(
      DslWebEmbedBridgeWiring.shouldUseInterceptRequest(
        lightweight: true,
        hasMediaListener: false,
        hasAdBlockRules: true,
        isWindowsOverride: false,
      ),
      isTrue,
    );
    expect(
      DslWebEmbedBridgeWiring.shouldUseInterceptRequest(
        lightweight: false,
        hasMediaListener: true,
        hasAdBlockRules: true,
        isWindowsOverride: true,
      ),
      isFalse,
    );

    expect(DslWebEmbedBridgeWiring.resolveInitialBrowserUa(propUa: 'auto', isMobileOverride: true), 'mobile');
    expect(DslWebEmbedBridgeWiring.resolveInitialBrowserUa(propUa: 'auto', isMobileOverride: false), 'desktop');
    expect(DslWebEmbedBridgeWiring.resolveInitialBrowserUa(propUa: 'desktop', isMobileOverride: true), 'mobile');
    expect(DslWebEmbedBridgeWiring.resolveInitialBrowserUa(propUa: 'desktop', uaExplicit: true, isMobileOverride: true), 'desktop');
    expect(DslWebEmbedBridgeWiring.resolveInitialBrowserUa(propUa: 'CustomUA/1.0', isMobileOverride: true), 'CustomUA/1.0');

    final autoCfg = EmbeddedWebviewConfig.fromRaw(
      rawUrl: 'https://example.org',
      extra: const {'ua': 'auto'},
      isDesktopPlatformOverride: false,
    );
    expect(autoCfg.customUa, isNull);
    expect(autoCfg.defaultDesktopUa, isFalse);

    expect(HikerAdBlocker.instance.hasActiveRules, isFalse);

    expect(
      DslWebEmbedBridgeWiring.shouldUseOnLoadResource(hasMediaListener: false, debugCaptureEnabled: false),
      isFalse,
    );
    expect(
      DslWebEmbedBridgeWiring.shouldUseOnLoadResource(hasMediaListener: true, debugCaptureEnabled: false),
      isTrue,
    );
    expect(
      DslWebEmbedBridgeWiring.shouldUseOnLoadResource(hasMediaListener: false, debugCaptureEnabled: true),
      isTrue,
    );
    final lightweightSettings = DslWebEmbedBridgeWiring.buildSettings(
      cfg: autoCfg,
      allowNewTabs: true,
      useShouldInterceptRequest: false,
      useHybridComposition: false,
      useOnLoadResource: false,
    );
    expect(lightweightSettings.useOnLoadResource, isFalse);
    expect(lightweightSettings.useShouldInterceptRequest, isFalse);
    expect(lightweightSettings.useHybridComposition, isFalse);
  });
}
