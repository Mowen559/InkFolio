import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/appearance_config_service.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_host_bridge.dart';
import 'package:deepcloud_mobile/core/market/rule_share_service.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_toolkit_host_actions.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_preview_page.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_shell_widgets.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/appearance_settings_sheet.dart';
import 'package:deepcloud_mobile/presentation/theme/app_theme.dart';
import 'package:deepcloud_mobile/presentation/theme/system_ui_style_helper.dart';

void main() {
  final service = AppearanceConfigService.instance;
  final memStore = <String, String>{};
  Widget buildAppearanceRoot(Widget home) => AnimatedBuilder(
        animation: service,
        builder: (context, _) => MaterialApp(
          theme: AppTheme.buildLightTheme(service.accentColor),
          darkTheme: AppTheme.buildDarkTheme(service.accentColor),
          themeMode: service.themeMode,
          home: home,
        ),
      );

  setUp(() async {
    memStore.clear();
    service.debugVarReaderOverride = (key) async => memStore[key];
    service.debugVarWriterOverride = (key, value) async => memStore[key] = value;
    await service.resetDefaults();
  });

  tearDown(() async {
    await service.resetDefaults();
    service.debugVarReaderOverride = null;
    service.debugVarWriterOverride = null;
  });

  test('AppearanceConfigService persists and reloads all four dimensions', () async {
    await service.setThemeModePref(AppThemeModePref.dark);
    await service.setAccentColor(0xFFE11D48);
    await service.setLiquidGlassEnabled(true);
    await service.setStatusBarMode(AppStatusBarMode.lightIcons);

    expect(memStore[AppearanceConfigService.storageKey], isNotNull);
    final savedSnapshot = Map<String, String>.from(memStore);

    await service.resetDefaults();
    memStore.addAll(savedSnapshot);
    await service.init(force: true);

    expect(service.themeModePref, AppThemeModePref.dark);
    expect(service.themeMode, ThemeMode.dark);
    expect(service.accentColorValue, 0xFFE11D48);
    expect(service.liquidGlassEnabled, isTrue);
    expect(service.statusBarMode, AppStatusBarMode.lightIcons);
  });

  test('background mode labels preserve existing persisted keys across reloads', () async {
    expect(AppThemeModePref.auto.label, '跟随系统');
    expect(AppThemeModePref.light.label, '日间');
    expect(AppThemeModePref.dark.label, '黑夜');

    await service.setThemeModePref(AppThemeModePref.dark);
    for (final mode in AppThemeModePref.values) {
      await service.setThemeModePref(mode);
      final stored = Map<String, dynamic>.from(jsonDecode(memStore[AppearanceConfigService.storageKey]!) as Map);
      expect(stored['themeMode'], mode.key);

      await service.resetDefaults();
      memStore[AppearanceConfigService.storageKey] = jsonEncode(stored);
      await service.init(force: true);
      expect(service.themeModePref, mode);
    }
  });

  test('AppTheme builders and SystemUiStyleHelper honor accent & statusBarMode', () {
    const cyan = Color(0xFF06B6D4);
    const violet = Color(0xFF8B5CF6);
    expect(AppTheme.buildLightTheme(cyan).colorScheme.primary, cyan);
    expect(AppTheme.buildDarkTheme(violet).colorScheme.primary, violet);
    expect(AppTheme.lightTheme.colorScheme.primary, AppTheme.primaryColor);
    expect(AppTheme.darkTheme.colorScheme.primary, AppTheme.primaryLight);

    final lightIcons = SystemUiStyleHelper.overlayStyle(
      Brightness.light,
      statusBarMode: AppStatusBarMode.lightIcons,
    );
    final darkIcons = SystemUiStyleHelper.overlayStyle(
      Brightness.dark,
      statusBarMode: AppStatusBarMode.darkIcons,
    );
    expect(lightIcons.statusBarIconBrightness, Brightness.light);
    expect(darkIcons.statusBarIconBrightness, Brightness.dark);
  });

  testWidgets('AppearanceSettingsTile opens sheet and mutates config live', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Padding(padding: EdgeInsets.all(16), child: AppearanceSettingsTile()),
        ),
      ),
    );

    expect(find.text('外观与主题'), findsOneWidget);
    await tester.tap(find.text('外观与主题'));
    await tester.pumpAndSettle();

    expect(find.text('主题强调色'), findsOneWidget);
    expect(find.text('背景模式'), findsOneWidget);
    expect(find.text('跟随系统'), findsOneWidget);
    expect(find.text('日间'), findsOneWidget);
    expect(find.text('黑夜'), findsOneWidget);
    await tester.tap(find.text('日间'));
    await tester.pump();
    expect(service.themeModePref, AppThemeModePref.light);
    await tester.tap(find.text('黑夜'));
    await tester.pump();
    await tester.tap(find.text('玫瑰红'));
    await tester.pump();
    await tester.tap(find.text('液态玻璃材质'));
    await tester.pump();
    await tester.ensureVisible(find.text('浅色图标'));
    await tester.tap(find.text('浅色图标'));
    await tester.pump();

    expect(service.themeModePref, AppThemeModePref.dark);
    expect(service.accentColorValue, 0xFFE11D48);
    expect(service.liquidGlassEnabled, isTrue);
    expect(service.statusBarMode, AppStatusBarMode.lightIcons);

    await tester.tap(find.text('恢复默认'));
    await tester.pump();
    expect(service.themeModePref, AppThemeModePref.auto);
    expect(service.accentColorValue, AppearanceConfigService.defaultAccentColorValue);
    expect(service.liquidGlassEnabled, isFalse);
    expect(service.statusBarMode, AppStatusBarMode.auto);
  });

  testWidgets('DslEditorialThemeScope & DslSidebarShell follow native appearance and liquid glass', (tester) async {
    BuildContext? capturedChildCtx;
    final stageFocusNode = FocusNode();
    addTearDown(stageFocusNode.dispose);
    await tester.pumpWidget(
      buildAppearanceRoot(
        DslEditorialThemeScope(
          surfaceMode: 'auto',
          enabled: true,
          child: Scaffold(
            body: DslSidebarShell(
              brandTitle: '影客',
              activeValue: 'home',
              sections: const [
                {
                  'title': '媒体',
                  'items': [
                    {'value': 'home', 'label': '推荐', 'icon': 'home'},
                  ],
                },
              ],
              footerItems: const [
                {'value': 'settings', 'label': '设置', 'icon': 'settings'},
              ],
              sidebarWidth: 210,
              loading: false,
              stageFocusNode: stageFocusNode,
              onSelect: (_, __) {},
              child: Builder(
                builder: (ctx) {
                  capturedChildCtx = ctx;
                  return const Text('正文内容');
                },
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(BackdropFilter), findsNothing);
    expect(Theme.of(capturedChildCtx!).brightness, Brightness.light);

    await service.setThemeModePref(AppThemeModePref.dark);
    await service.setAccentColor(0xFF06B6D4);
    await service.setLiquidGlassEnabled(true);
    await tester.pumpAndSettle();

    expect(find.byType(BackdropFilter), findsWidgets);
    expect(Theme.of(capturedChildCtx!).brightness, Brightness.dark);
    expect(Theme.of(capturedChildCtx!).colorScheme.primary, const Color(0xFF06B6D4));
  });

  testWidgets('hostSettings and toolkitAppearance open native AppearanceSettingsSheet', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Column(
              children: [
                TextButton(
                  onPressed: () => DslHostBridge.handleOpenHost(ctx, 'hostSettings'),
                  child: const Text('openHost'),
                ),
                TextButton(
                  onPressed: () => DslToolkitHostActions.handleTarget(ctx, 'toolkitAppearance'),
                  child: const Text('openToolkit'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('openHost'));
    await tester.pumpAndSettle();
    expect(find.text('主题强调色'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('openToolkit'));
    await tester.pumpAndSettle();
    expect(find.text('状态栏'), findsOneWidget);
  });

  testWidgets('DeepAppPackage & DslEmbeddedPortalView resist String fields without Map? cast crash', (tester) async {
    DslHostBridge.debugLoadAppPrefsOverride = (_) async => <String, dynamic>{};
    addTearDown(() => DslHostBridge.debugLoadAppPrefsOverride = null);
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': jsonEncode({'id': 'ysc-vod-matrix', 'name': '影视仓多源直连矩阵', 'entryPage': 'home'}),
      'pages': jsonEncode({
        'home': jsonEncode({
          'title': '影视仓多源直连矩阵',
          'onLoad': [
            {'type': 'fetchPipeline', 'pipeline': 'fetchHome', 'assignTo': 'state.items'},
          ],
          'root': jsonEncode({
            'id': 'root',
            'type': 'Page',
            'children': [
              {'id': 'hero', 'type': 'HeroBanner', 'bind': r'${state.items}'},
            ],
          }),
        }),
      }),
      'pipelines': jsonEncode({
        'fetchHome': jsonEncode([
          {'op': 'http', 'url': 'https://example.invalid/vod'}
        ]),
      }),
      'components': '',
    });
    expect(pkg.id, 'ysc-vod-matrix');
    expect(pkg.pages['home']?.title, '影视仓多源直连矩阵');
    expect(pkg.pipelines['fetchHome']?.length, 1);

    final brokenPipelinePkg = jsonEncode({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'ysc-vod-matrix', 'name': '影视仓多源直连矩阵', 'entryPage': 'home'},
      'pages': {
        'home': {
          'title': '首页',
          'state': {'items': []},
          'onLoad': [
            {'type': 'fetchPipeline', 'pipeline': 'missingPipe', 'assignTo': 'state.items'},
          ],
          'root': {
            'id': 'r',
            'type': 'Page',
            'children': [
              {'id': 'hero', 'type': 'HeroBanner', 'bind': r'${state.items}'},
            ],
          },
        },
      },
    });
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DslEmbeddedPortalView(sourceJson: brokenPipelinePkg))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('缺少数据管道'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('暂无片单数据'), findsOneWidget);

    final doubleEncoded = jsonEncode(jsonEncode({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'ysc-vod-matrix', 'name': '影视仓多源直连矩阵', 'entryPage': 'home'},
      'pages': {
        'home': {
          'title': '首页',
          'root': {'id': 'r', 'type': 'Page'},
        },
      },
    }));

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DslEmbeddedPortalView(sourceJson: doubleEncoded))));
    await tester.pump();
    expect(tester.takeException(), isNull);

    final rule = HikerRule.fromJson({'title': '矩阵', 'sourceJson': doubleEncoded});
    expect(rule.sourceJson, doubleEncoded);

    final fullDeepRule = HikerRule.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'ysc-vod-matrix', 'name': '影视仓多源直连矩阵', 'version': 1, 'entryPage': 'home'},
      'pipelines': {
        'fetchHome': {
          'steps': [
            {'op': 'http', 'url': 'https://example.invalid/vod'},
          ],
        },
      },
      'pages': {
        'home': {
          'title': '首页',
          'root': {'id': 'r', 'type': 'Page'},
        },
      },
    });
    final exported = RuleShareService.instance.sanitizeRuleForExport(fullDeepRule);
    expect(exported['source_json'], isNotNull);
    final reimported = HikerRule.fromJson(exported);
    final roundTripPkg = DeepAppPackage.fromJson(Map<String, dynamic>.from(jsonDecode(reimported.sourceJson!) as Map));
    expect(roundTripPkg.id, 'ysc-vod-matrix');
    expect(roundTripPkg.pipelines['fetchHome']?.length, 1);
  });
}
