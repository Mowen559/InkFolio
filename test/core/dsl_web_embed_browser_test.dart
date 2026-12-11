import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_web_embed_controller.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_app_host_page.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_web_embed_widget.dart';

void main() {
  tearDown(() {
    DslWebEmbedWidget.debugWebViewBuilder = null;
  });

  test('normalizeDslWebUrl safely normalizes domains and blocks dangerous schemes', () {
    expect(normalizeDslWebUrl('about:blank').url, 'about:blank');
    expect(normalizeDslWebUrl('example.com/path').url, 'https://example.com/path');
    expect(normalizeDslWebUrl('localhost:8080/home').url, 'http://localhost:8080/home');
    expect(normalizeDslWebUrl('javascript:alert(1)').blocked, isTrue);
    expect(normalizeDslWebUrl('vbscript:msgbox(1)').blocked, isTrue);
    expect(normalizeDslWebUrl('file:///C:/Windows/win.ini').blocked, isTrue);
    expect(
      normalizeDslWebUrl('dsl test', searchTemplate: 'https://example.com/search?q={query}').url,
      'https://example.com/search?q=dsl%20test',
    );
  });

  testWidgets('DeepAppHostPage renders fullViewport WebEmbed, Input.onSubmit, webCommand, and lifecycle events',
      (tester) async {
    void Function(String title)? fireTitleChange;
    void Function(int progress)? fireProgress;
    void Function(String url)? fireNewTab;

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
    }) {
      fireTitleChange = emitTitleChange;
      fireProgress = emitProgress;
      fireNewTab = emitNewTab;
      return Container(
        key: ValueKey('mock_web_$nodeId'),
        alignment: Alignment.center,
        child: Text('TEST_WEB:$initialUrl|ua:$uaMode'),
      );
    };

    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'dslContract': 'v3',
      'app': {'id': 'browser-test-v3', 'name': '白盒浏览器单测', 'version': 1, 'entryPage': 'home'},
      'styleRecipe': {'preset': 'editorial', 'brandAccent': 'ocean'},
      'pages': {
        'home': {
          'title': '白盒浏览器',
          'state': {
            'tab': 'browser',
            'currentUrl': 'about:blank',
            'engineUrl': 'https://example.com/search?q={query}',
            'pageTitle': '新标签页',
            'progress': 100,
            'loading': false,
          },
          'root': {
            'id': 'root',
            'type': 'Page',
            'children': [
              {
                'id': 'tabs',
                'type': 'TopTabs',
                'props': {
                  'activeValue': r'${state.tab}',
                  'items': [
                    {'key': 'browser', 'label': r'视口 · ${state.pageTitle}'},
                  ],
                },
                'children': [
                  {
                    'id': 'pane_browser',
                    'type': 'Column',
                    'props': {'viewKey': 'browser'},
                    'style': {'gap': 'sm', 'flex': 1},
                    'children': [
                      {
                        'id': 'toolbar',
                        'type': 'Row',
                        'style': {'gap': 'xs'},
                        'children': [
                          {
                            'id': 'btn_reload',
                            'type': 'ActionButton',
                            'props': {'label': '刷新'},
                            'onClick': [{'type': 'webCommand', 'target': 'mainBrowser', 'command': 'reload'}],
                          },
                          {
                            'id': 'btn_ua',
                            'type': 'ActionButton',
                            'props': {'label': '切UA'},
                            'onClick': [{'type': 'webCommand', 'target': 'mainBrowser', 'command': 'setUa', 'ua': 'mobile'}],
                          },
                          {
                            'id': 'addr_input',
                            'type': 'Input',
                            'style': {'flex': 1},
                            'props': {
                              'field': 'urlInput',
                              'value': r'${state.currentUrl}',
                              'placeholder': '输入网址',
                            },
                            'onSubmit': [
                              {
                                'type': 'webCommand',
                                'target': 'mainBrowser',
                                'command': 'loadUrl',
                                'url': r'${event.value}',
                                'searchTemplate': r'${state.engineUrl}',
                              },
                            ],
                          },
                        ],
                      },
                      {
                        'id': 'prog_if',
                        'type': 'If',
                        'props': {'condition': {'value': r'${state.loading}', 'eq': true}},
                        'children': [
                          {'id': 'prog_bar', 'type': 'Progress', 'props': {'value': r'${state.progress}', 'max': 100}},
                        ],
                      },
                      {
                        'id': 'mainBrowser',
                        'type': 'WebEmbed',
                        'style': {'flex': 1},
                        'props': {'url': 'about:blank', 'fullViewport': true, 'allowNewTabs': true},
                        'events': {
                          'onUrlChange': [
                            {'type': 'setState', 'patch': {'currentUrl': r'${event.url}'}},
                          ],
                          'onTitleChange': [
                            {'type': 'setState', 'patch': {'pageTitle': r'${event.title}'}},
                          ],
                          'onProgress': [
                            {'type': 'setState', 'patch': {'progress': r'${event.progress}', 'loading': r'${event.loading}'}},
                          ],
                          'onNewTab': [
                            {'type': 'webCommand', 'target': 'mainBrowser', 'command': 'loadUrl', 'url': r'${event.url}'},
                            {'type': 'setState', 'patch': {'currentUrl': r'${event.url}'}},
                          ],
                        },
                      },
                    ],
                  },
                ],
              },
            ],
          },
        },
      },
    });

    await tester.pumpWidget(
      MaterialApp(
        home: DeepAppHostPage(
          pkg: pkg,
          customExecutor: DslIsolateExecutor(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('TEST_WEB:about:blank|ua:desktop'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 1. 地址栏输入域名并回车触发 Input.onSubmit -> webCommand(loadUrl) 自动补全 https://
    await tester.enterText(find.byType(TextField), 'example.com/hello');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(find.text('TEST_WEB:https://example.com/hello|ua:desktop'), findsOneWidget);

    // 1b. 输入搜索关键词并通过声明式 searchTemplate 展开搜索 URL
    await tester.enterText(find.byType(TextField), 'flutter release');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(find.text('TEST_WEB:https://example.com/search?q=flutter%20release|ua:desktop'), findsOneWidget);

    // 2. 触发 onTitleChange / onProgress 事件驱动 UI 联动更新
    fireTitleChange?.call('Example Title');
    fireProgress?.call(45);
    await tester.pumpAndSettle();
    expect(find.textContaining('Example Title'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    // 3. 点击切UA触发 webCommand(setUa)
    await tester.tap(find.text('切UA'));
    await tester.pumpAndSettle();
    expect(find.text('TEST_WEB:https://example.com/search?q=flutter%20release|ua:mobile'), findsOneWidget);

    // 4. 触发 onNewTab 驱动 webCommand(loadUrl) 并同步地址栏状态
    fireNewTab?.call('https://example.org/tab2');
    await tester.pumpAndSettle();
    expect(find.text('TEST_WEB:https://example.org/tab2|ua:mobile'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text, 'https://example.org/tab2');
  });
}
