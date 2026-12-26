import 'package:deepcloud_mobile/core/browser/browser_app_launcher.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    BrowserAppLauncher.resolveAppOverride = null;
    BrowserAppLauncher.resolveAppByIdOverride = null;
    BrowserAppLauncher.launchExternalOverride = null;
    ContributionRegistry.instance.resetAllForTest();
  });

  test('isHttpUrl and extractHttpUrlFromArgs validate http(s) URLs strictly', () {
    expect(BrowserAppLauncher.isHttpUrl('https://example.org/docs'), isTrue);
    expect(BrowserAppLauncher.isHttpUrl('http://127.0.0.1:8080/a'), isTrue);
    expect(BrowserAppLauncher.isHttpUrl('javascript:alert(1)'), isFalse);
    expect(BrowserAppLauncher.isHttpUrl('deepcloud://agent/search'), isFalse);
    expect(BrowserAppLauncher.isHttpUrl('not a url'), isFalse);
    expect(
      BrowserAppLauncher.extractHttpUrlFromArgs(['--flag', '"https://example.com/p?x=1"']),
      'https://example.com/p?x=1',
    );
  });

  testWidgets('openUrl prompts install/import or external browser when 墨海浏览器 is missing', (tester) async {
    BrowserAppLauncher.resolveAppOverride = () async => null;
    Uri? externalOpened;
    BrowserAppLauncher.launchExternalOverride = (uri) async {
      externalOpened = uri;
      return true;
    };

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => BrowserAppLauncher.openUrl(ctx, 'https://example.org/news'),
              child: const Text('OPEN'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();

    expect(find.text('尚未安装「墨海浏览器」'), findsOneWidget);
    expect(find.text('导入规则'), findsOneWidget);
    expect(find.text('系统浏览器打开'), findsOneWidget);

    await tester.tap(find.text('系统浏览器打开'));
    await tester.pumpAndSettle();
    expect(externalOpened?.toString(), 'https://example.org/news');
  });

  test('findInstalledBrowserApp prioritizes enabled browser-provider role over legacy ID', () async {
    ContributionRegistry.instance.providers.register(
      const ContributedProviderDescriptor(
        id: 'custom-browser:browser-provider:openUrl',
        providerId: 'custom-browser-app',
        role: BrowserAppLauncher.browserRole,
        pipeline: 'openUrl',
        priority: 10,
      ),
    );
    final customPkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {
        'id': 'custom-browser-app',
        'name': '自定义浏览器',
        'version': 1,
        'entryPage': 'home',
      },
      'roles': [BrowserAppLauncher.browserRole],
      'pages': {
        'home': {
          'title': '首页',
          'root': {'id': 'r', 'type': 'Page', 'children': []},
        },
      },
    });
    BrowserAppLauncher.resolveAppByIdOverride = (id) async => id == 'custom-browser-app' ? customPkg : null;

    final resolved = await BrowserAppLauncher.findInstalledBrowserApp();
    expect(resolved?.id, 'custom-browser-app');
  });

  test('findInstalledBrowserApp respects disabled state on fallback legacy ID', () async {
    final legacyPkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {
        'id': BrowserAppLauncher.browserAppId,
        'name': BrowserAppLauncher.browserDisplayName,
        'version': 3,
        'entryPage': 'home',
      },
      'pages': {
        'home': {
          'title': '首页',
          'root': {'id': 'r', 'type': 'Page', 'children': []},
        },
      },
    });
    BrowserAppLauncher.resolveAppByIdOverride = (id) async =>
        id == BrowserAppLauncher.browserAppId ? legacyPkg : null;
    await ContributionRegistry.instance.setPackageEnabled(BrowserAppLauncher.browserAppId, false);

    expect(await BrowserAppLauncher.findInstalledBrowserApp(), isNull);
  });
}
