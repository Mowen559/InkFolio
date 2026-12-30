import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/navigation/safe_navigator.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_app_host_page.dart';

DeepAppPackage _sampleYingkeLikePkg() {
  return DeepAppPackage.fromJson({
    'id': 'test-yingke-dedupe',
    'name': '影客测试',
    'version': 2,
    'contractVersion': 2,
    'entryPage': 'home',
    'pages': {
      'home': {
        'title': '首页',
        'root': {
          'id': 'home_root',
          'type': 'Page',
          'children': [
            {
              'id': 'btn_detail_a',
              'type': 'ActionButton',
              'props': {'label': '打开剧A'},
              'onClick': [
                {
                  'type': 'navigate',
                  'page': 'detail',
                  'params': {'id': 'vod_a', 'title': '剧A'},
                }
              ],
            },
            {
              'id': 'btn_self_home',
              'type': 'ActionButton',
              'props': {'label': '回到首页'},
              'onClick': [
                {'type': 'navigate', 'page': 'home'}
              ],
            },
          ],
        },
      },
      'detail': {
        'title': '详情页',
        'root': {
          'id': 'detail_root',
          'type': 'Page',
          'children': [
            {
              'id': 'btn_self_detail',
              'type': 'ActionButton',
              'props': {'label': '刷新当前详情'},
              'onClick': [
                {
                  'type': 'navigate',
                  'page': 'detail',
                  'params': {'id': 'vod_a', 'title': '剧A'},
                }
              ],
            },
            {
              'id': 'btn_detail_b',
              'type': 'ActionButton',
              'props': {'label': '打开剧B'},
              'onClick': [
                {
                  'type': 'navigate',
                  'page': 'detail',
                  'params': {'id': 'vod_b', 'title': '剧B'},
                }
              ],
            },
            {
              'id': 'btn_back_home',
              'type': 'ActionButton',
              'props': {'label': '返回首页'},
              'onClick': [
                {'type': 'navigate', 'page': 'home'}
              ],
            },
          ],
        },
      },
    },
  });
}

void main() {
  setUp(() {
    SafeNavigatorDedupe.resetForTest();
  });

  test('canonicalParamsSignature is stable across map key orders', () {
    final a = SafeNavigator.canonicalParamsSignature({'b': 2, 'a': {'y': 1, 'x': 3}});
    final b = SafeNavigator.canonicalParamsSignature({'a': {'x': 3, 'y': 1}, 'b': 2});
    expect(a, b);
    expect(
      SafeNavigator.deepAppRouteKey('yingke', 'detail', {'title': '剧A', 'id': '1'}),
      SafeNavigator.deepAppRouteKey('yingke', 'detail', {'id': '1', 'title': '剧A'}),
    );
  });

  test('runWithNavLock blocks concurrent async navigation with same key and releases afterwards', () async {
    final completer = Completer<String>();
    var calls = 0;

    final first = SafeNavigator.runWithNavLock('frame_sub:1:p:/a', () async {
      calls++;
      return completer.future;
    });
    final second = SafeNavigator.runWithNavLock('frame_sub:1:p:/a', () async {
      calls++;
      return 'duplicate';
    });

    expect(await second, isNull);
    expect(calls, 1);

    completer.complete('ok');
    expect(await first, 'ok');

    final third = await SafeNavigator.runWithNavLock('frame_sub:1:p:/a', () async => 'reenter');
    expect(third, 'reenter');
  });

  testWidgets('SafeNavigator.pushUnique ignores duplicate top route and allows distinct routes', (tester) async {
    final pushedNames = <String>[];
    final testObserver = _CountingObserver(pushedNames);

    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [SafeNavigator.observer, testObserver],
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Column(
              children: [
                TextButton(
                  onPressed: () => SafeNavigator.pushUnique(
                    ctx,
                    MaterialPageRoute(
                      settings: const RouteSettings(name: '/detail'),
                      builder: (_) => const Scaffold(body: Text('DETAIL_A')),
                    ),
                    dedupeKey: 'detail:r1:a',
                  ),
                  child: const Text('PUSH_A'),
                ),
                TextButton(
                  onPressed: () => SafeNavigator.pushNamedUnique(ctx, '/favorites_history'),
                  child: const Text('PUSH_FAV'),
                ),
              ],
            ),
          ),
        ),
        onGenerateRoute: (settings) {
          if (settings.name == '/favorites_history') {
            return MaterialPageRoute(
              settings: settings,
              builder: (_) => const Scaffold(body: Text('FAV_PAGE')),
            );
          }
          return null;
        },
      ),
    );

    // 连续推两次相同页面只应推入 1 次
    final ctx = tester.element(find.text('PUSH_A'));
    SafeNavigator.pushUnique(
      ctx,
      MaterialPageRoute(settings: const RouteSettings(name: '/detail'), builder: (_) => const Scaffold(body: Text('DETAIL_A'))),
      dedupeKey: 'detail:r1:a',
    );
    await tester.pumpAndSettle();
    SafeNavigator.pushUnique(
      tester.element(find.text('DETAIL_A')),
      MaterialPageRoute(settings: const RouteSettings(name: '/detail'), builder: (_) => const Scaffold(body: Text('DETAIL_A'))),
      dedupeKey: 'detail:r1:a',
    );
    await tester.pumpAndSettle();
    expect(pushedNames.where((n) => n == '/detail').length, 1);

    // 不同参数应正常继续压栈
    SafeNavigator.pushUnique(
      tester.element(find.text('DETAIL_A')),
      MaterialPageRoute(settings: const RouteSettings(name: '/detail'), builder: (_) => const Scaffold(body: Text('DETAIL_B'))),
      dedupeKey: 'detail:r1:b',
    );
    await tester.pumpAndSettle();
    expect(pushedNames.where((n) => n == '/detail').length, 2);

    // 命名路由去重且保留 settings.name
    SafeNavigator.pushNamedUnique(tester.element(find.text('DETAIL_B')), '/favorites_history');
    await tester.pumpAndSettle();
    SafeNavigator.pushNamedUnique(tester.element(find.text('FAV_PAGE')), '/favorites_history');
    await tester.pumpAndSettle();
    expect(pushedNames.where((n) => n == '/favorites_history').length, 1);
  });

  testWidgets('DeepAppHostPage refreshes in place on self-navigate and pops on entryPage even for v2 contract', (tester) async {
    final pkg = _sampleYingkeLikePkg();
    final pushes = <String>[];
    final testObserver = _CountingObserver(pushes);

    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [SafeNavigator.observer, testObserver],
        home: DeepAppHostPage(pkg: pkg, initialPage: 'home'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    // 首页点「回到首页」(同页同参) -> 不得压栈
    await tester.tap(find.text('回到首页'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(pushes.where((n) => n == '/deep_app').length, 0);

    // 打开剧A详情页 -> 栈深 +1
    await tester.tap(find.text('打开剧A'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('刷新当前详情'), findsOneWidget);
    expect(pushes.where((n) => n == '/deep_app').length, 1);

    // 在剧A详情页点同页同参 navigate -> 必须原地刷新不叠加
    await tester.tap(find.text('刷新当前详情'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(pushes.where((n) => n == '/deep_app').length, 1);

    // 在剧A详情页点剧B -> 不同参数允许压栈
    await tester.tap(find.text('打开剧B'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(pushes.where((n) => n == '/deep_app').length, 2);

    // 在 v2 契约详情页点「返回首页」(entryPage 无参) -> 直接 pop 而非叠加新首页
    await tester.tap(find.text('返回首页'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(pushes.where((n) => n == '/deep_app').length, 2);
    expect(find.text('刷新当前详情'), findsOneWidget);
  });
}

class _CountingObserver extends NavigatorObserver {
  final List<String> pushedNames;
  _CountingObserver(this.pushedNames);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final name = route.settings.name;
    if (name != null) pushedNames.add(name);
  }
}
