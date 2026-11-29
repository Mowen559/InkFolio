import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_shell_widgets.dart';

void main() {
  tearDown(() {
    DeviceProfile.overrideMode = FormFactorOverride.auto;
    DeviceProfile.setNativeCapabilitiesForTest(null);
  });

  group('DeviceProfile 多信号硬件判定防误判测试', () {
    test('高 DPI 缩放或外接飞鼠的真 Android TV 绝不误判为手机', () {
      const tvCaps = NativeDeviceCapabilities(
        isTelevisionUiMode: true,
        hasLeanback: true,
        hasTouchscreen: false,
      );
      expect(
        DeviceProfile.resolveNonDesktopFormFactor(
          size: const Size(853, 480),
          orientation: Orientation.landscape,
          navigationMode: NavigationMode.traditional,
          capabilities: tvCaps,
        ),
        DeviceFormFactor.tv,
      );

      // 无 UI_MODE_TYPE_TELEVISION 但具备 Leanback 且无触控屏的国产盒子
      const boxCaps = NativeDeviceCapabilities(
        isTelevisionUiMode: false,
        hasLeanback: true,
        hasTouchscreen: false,
      );
      expect(
        DeviceProfile.resolveNonDesktopFormFactor(
          size: const Size(640, 360),
          orientation: Orientation.landscape,
          navigationMode: NavigationMode.traditional,
          capabilities: boxCaps,
        ),
        DeviceFormFactor.tv,
      );
    });

    test('带触控屏的手机连接外接键盘或 16:9 高 DPI 横屏绝不误判为 TV', () {
      const phoneCaps = NativeDeviceCapabilities(
        isTelevisionUiMode: false,
        hasLeanback: false,
        hasTouchscreen: true,
        hasTelephony: true,
      );
      // 外接键盘/手柄触发 directional
      expect(
        DeviceProfile.resolveNonDesktopFormFactor(
          size: const Size(390, 844),
          orientation: Orientation.portrait,
          navigationMode: NavigationMode.directional,
          capabilities: phoneCaps,
        ),
        DeviceFormFactor.phone,
      );
      // 开发者调整最小宽度至 540dp 横屏 16:9
      expect(
        DeviceProfile.resolveNonDesktopFormFactor(
          size: const Size(960, 540),
          orientation: Orientation.landscape,
          navigationMode: NavigationMode.traditional,
          capabilities: phoneCaps,
        ),
        DeviceFormFactor.phone,
      );
      // 无原生能力快照时，小屏手机触发 directional 也不误判 TV
      expect(
        DeviceProfile.resolveNonDesktopFormFactor(
          size: const Size(390, 844),
          orientation: Orientation.portrait,
          navigationMode: NavigationMode.directional,
        ),
        DeviceFormFactor.phone,
      );
    });

    test('触控平板大屏保持 tablet，即使连接键盘触发 directional 也不误入 TV', () {
      const tabletCaps = NativeDeviceCapabilities(
        isTelevisionUiMode: false,
        hasLeanback: false,
        hasTouchscreen: true,
        hasTelephony: false,
      );
      expect(
        DeviceProfile.resolveNonDesktopFormFactor(
          size: const Size(1280, 800),
          orientation: Orientation.landscape,
          navigationMode: NavigationMode.directional,
          capabilities: tabletCaps,
        ),
        DeviceFormFactor.tablet,
      );
    });

    testWidgets('DslSidebarShell 手机端底栏保留第 7 个入口（设置）且无溢出', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.phone;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(390, 844)),
            child: Scaffold(
              body: DslSidebarShell(
                brandTitle: '影客',
                activeValue: 'home',
                sections: const [
                  {
                    'items': [
                      {'label': '搜索', 'value': 'search', 'icon': 'search'},
                      {'label': '首页', 'value': 'home', 'icon': 'home'},
                      {'label': '收藏', 'value': 'favorites', 'icon': 'favorite'},
                      {'label': '追更', 'value': 'tracking', 'icon': 'tracking'},
                      {'label': '历史', 'value': 'history', 'icon': 'history'},
                      {'label': '资源', 'value': 'sources', 'icon': 'source'},
                    ],
                  },
                ],
                footerItems: const [
                  {'label': '设置', 'value': 'settings', 'icon': 'settings'},
                ],
                sidebarWidth: 208,
                loading: false,
                stageFocusNode: FocusNode(),
                onSelect: (_, __) {},
                child: const Text('Content'),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('设置'), findsOneWidget);
      expect(find.text('资源'), findsOneWidget);
    });

    testWidgets('DeepPageRenderer Grid 按 DeviceProfile 精准区分低宽真 TV 与横屏手机列数', (tester) async {
      final pkg = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'test-grid', 'name': 'GridTest', 'version': 1, 'entryPage': 'home'},
        'pages': {
          'home': {
            'title': '首页',
            'targets': ['desktop', 'mobile'],
            'root': {
              'id': 'sh1',
              'type': 'SidebarShell',
              'props': {
                'brandTitle': '测试',
                'activeValue': 'home',
                'sections': [
                  {
                    'items': [
                      {'label': '首页', 'value': 'home', 'icon': 'home'},
                    ],
                  },
                ],
                'footerItems': [],
              },
              'children': [
                {
                  'id': 'g1',
                  'type': 'Grid',
                  'props': {'columns': {'tv': 6, 'desktop': 4, 'mobile': 3}},
                  'bind': r'${state.items}',
                  'itemTemplate': {'id': 'c1', 'type': 'Text', 'props': {'text': r'${item.title}'}},
                },
              ],
            },
          },
        },
      });
      final state = {
        'items': [for (var i = 0; i < 6; i++) {'title': '片$i'}],
      };

      // 低宽真 TV (640x360) 应使用 tv: 6 列
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(640, 360)),
            child: Scaffold(
              body: DeepPageRenderer(
                pkg: pkg,
                root: pkg.mobilePages['home']!.root,
                state: state,
                onTriggerActions: (_, {event, index, item}) {},
              ),
            ),
          ),
        ),
      );
      final tvGrid = tester.widget<GridView>(find.byType(GridView));
      expect((tvGrid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount).crossAxisCount, 6);

      // 横屏手机 (844x390) 应保持 mobile: 3 列
      DeviceProfile.overrideMode = FormFactorOverride.phone;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(844, 390)),
            child: Scaffold(
              body: DeepPageRenderer(
                pkg: pkg,
                root: pkg.mobilePages['home']!.root,
                state: state,
                onTriggerActions: (_, {event, index, item}) {},
              ),
            ),
          ),
        ),
      );
      final phoneGrid = tester.widget<GridView>(find.byType(GridView));
      expect((phoneGrid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount).crossAxisCount, 3);
    });
  });
}
