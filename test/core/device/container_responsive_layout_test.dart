import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_v3_style_tokens.dart';
import 'package:deepcloud_mobile/presentation/theme/app_theme.dart';

void main() {
  tearDown(() {
    DeviceProfile.overrideMode = FormFactorOverride.auto;
    DeviceProfile.setNativeCapabilitiesForTest(null);
  });

  group('Container-first responsive layout', () {
    testWidgets('SplitRow folds vertically in narrow container even on wide desktop window', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 480, // 窄容器 < 600dp
                child: DslV3StyleTokens.buildContainerSplitRow(
                  gap: 12,
                  ratios: const [50, 50],
                  children: const [
                    SizedBox(key: Key('left_pane'), height: 40, child: Text('Left')),
                    SizedBox(key: Key('right_pane'), height: 40, child: Text('Right')),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final leftRect = tester.getRect(find.byKey(const Key('left_pane')));
      final rightRect = tester.getRect(find.byKey(const Key('right_pane')));
      expect(rightRect.top, greaterThanOrEqualTo(leftRect.bottom));
    });

    testWidgets('SplitRow renders side-by-side when container >= 600dp', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 720, // >= 600dp
                child: DslV3StyleTokens.buildContainerSplitRow(
                  gap: 12,
                  ratios: const [50, 50],
                  children: const [
                    SizedBox(key: Key('left_pane'), height: 40, child: Text('Left')),
                    SizedBox(key: Key('right_pane'), height: 40, child: Text('Right')),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final leftRect = tester.getRect(find.byKey(const Key('left_pane')));
      final rightRect = tester.getRect(find.byKey(const Key('right_pane')));
      expect(leftRect.top, equals(rightRect.top));
      expect(rightRect.left, greaterThan(leftRect.right));
    });

    testWidgets('DSL Grid inside narrow pane uses container columns instead of full screen width', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final pkg = DeepAppPackage.fromJson({
        'id': 'test_container_grid',
        'name': 'TestContainerGrid',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'dslContract': 'v3',
        'pages': {
          'home': {
            'id': 'home',
            'root': {
              'id': 'root',
              'type': 'Page',
              'children': [
                {
                  'id': 'grid1',
                  'type': 'Grid',
                  'bind': r'${state.items}',
                  'props': {
                    'columns': {'mobile': 2, 'desktop': 4, 'tv': 6},
                    'gap': 10,
                  },
                  'itemTemplate': {
                    'id': 'tpl',
                    'type': 'Text',
                    'props': {'text': r'${item.title}'},
                  },
                },
              ],
            },
          },
        },
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SizedBox(
              width: 460, // 窄侧栏/弹窗容器
              child: DeepPageRenderer(
                pkg: pkg,
                root: pkg.pages['home']!.root,
                state: const {
                  'items': [
                    {'title': 'Item1'},
                    {'title': 'Item2'},
                    {'title': 'Item3'},
                    {'title': 'Item4'},
                  ],
                },
                appState: const {},
                route: const {},
                form: const {},
                onTriggerActions: (_, {item, index, event}) async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final item1 = tester.getRect(find.text('Item1'));
      final item2 = tester.getRect(find.text('Item2'));
      final item3 = tester.getRect(find.text('Item3'));
      // mobile: 2 列 -> Item1/Item2 同行，Item3 换行
      expect(item1.top, equals(item2.top));
      expect(item3.top, greaterThan(item1.bottom));
    });
  });
}
