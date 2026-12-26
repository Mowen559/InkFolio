import 'package:deepcloud_mobile/core/browser/browser_dsl_store.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_web_embed_controller.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/components/browser/quark_browser_shell.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_floating_toolbar.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_web_embed_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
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
  });

  tearDown(() {
    BrowserDslStore.debugOverride = null;
    DslWebEmbedWidget.debugWebViewBuilder = null;
  });

  DeepNodeDefinition makeNode() => DeepNodeDefinition.fromJson({
        'id': 'mainBrowser',
        'type': 'WebEmbed',
        'props': {'chrome': 'quark'},
      });

  Map<String, dynamic> makeProps() => {
        'chrome': 'quark',
        'url': 'about:blank',
        'engines': [
          {'value': 'https://search.example/?q={query}', 'label': '示例搜索'},
          {'value': 'https://docs.example/?q={query}', 'label': '文档搜索'},
        ],
        'bookmarks': [
          {'id': 'b1', 'title': '示例站点', 'url': 'https://site.example'},
        ],
      };

  testWidgets('QuarkBrowserShell renders clean minimal start page and switches tabs', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final registry = DslWebEmbedRegistry();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuarkBrowserShell(
            node: makeNode(),
            props: makeProps(),
            registry: registry,
            onEmitEvent: (_, {event}) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.explore_rounded), findsNothing);
    expect(find.textContaining('星期'), findsOneWidget);
    expect(find.text('执行'), findsNothing);
    expect(find.text('示例站点'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('quark_tab_count_btn')));
    await tester.pumpAndSettle();
    expect(find.text('标签页 (1)'), findsOneWidget);
    await tester.tap(find.text('新建'));
    await tester.pumpAndSettle();
    expect(find.text('2'), findsOneWidget);
  });

  testWidgets('QuarkBrowserShell uses bottom thumb bar on mobile viewport', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuarkBrowserShell(
            node: makeNode(),
            props: makeProps(),
            onEmitEvent: (_, {event}) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('quark_tab_count_btn')), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back_ios_new_rounded), findsOneWidget);
    expect(find.byIcon(Icons.more_horiz_rounded), findsOneWidget);
  });

  testWidgets('DSL IconButton renders icon-only without fallback "执行" label', (tester) async {
    final node = DeepNodeDefinition.fromJson({
      'id': 'btnBack',
      'type': 'IconButton',
      'props': {'icon': 'arrow_back', 'tooltip': '后退'},
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DslActionIconButton(
            node: node,
            props: node.props,
            variant: '',
            item: null,
            index: null,
            onTrigger: (_, {item, index, event}) {},
          ),
        ),
      ),
    );
    expect(find.text('执行'), findsNothing);
    expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
  });

  testWidgets('Legacy cached browser-workbench JSON auto-upgrades to QuarkBrowserShell', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final legacyPkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'dslContract': 'v3',
      'app': {'id': 'browser-workbench-v3', 'name': '白盒浏览器', 'entryPage': 'home'},
      'pages': {
        'home': {
          'title': '白盒浏览器',
          'state': {
            'currentUrl': 'about:blank',
            'engines': [
              {'value': 'https://search.example/?q={query}', 'label': '示例引擎'},
            ],
            'bookmarks': [
              {'id': 'b1', 'title': '旧缓存站点', 'url': 'https://legacy.example'},
            ],
          },
          'root': {
            'id': 'bw_root',
            'type': 'Page',
            'children': [
              {
                'id': 'bw_desktop_tab_row',
                'type': 'Row',
                'children': [
                  {'id': 'bw_btn_new_tab', 'type': 'ActionButton', 'props': {'label': '+ 新建标签'}},
                ],
              },
              {
                'id': 'bw_stage',
                'type': 'If',
                'props': {'condition': {'value': '\${state.viewMode}', 'eq': 'start'}},
                'thenChild': {'id': 'bw_start_view', 'type': 'Column', 'children': []},
                'elseChild': {'id': 'mainBrowser', 'type': 'WebEmbed', 'props': {'fullViewport': true}},
              },
            ],
          },
        },
      },
    });
    final home = legacyPkg.mobilePages['home']!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeepPageRenderer(
            pkg: legacyPkg,
            root: home.root,
            state: home.state,
            onTriggerActions: (_, {item, index, event}) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(QuarkBrowserShell), findsOneWidget);
    expect(find.text('+ 新建标签'), findsNothing);
    expect(find.text('旧缓存站点'), findsOneWidget);
    expect(find.textContaining('星期'), findsOneWidget);
  });
}
