import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/appearance_config_service.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_cinema_sidebar.dart';
import 'package:deepcloud_mobile/presentation/theme/app_theme.dart';
import 'package:deepcloud_mobile/presentation/theme/system_ui_style_helper.dart';

void main() {
  final appearance = AppearanceConfigService.instance;

  setUp(() async {
    appearance.debugVarReaderOverride = (_) async => null;
    appearance.debugVarWriterOverride = (_, __) async {};
    await appearance.resetDefaults();
  });

  tearDown(() async {
    await appearance.resetDefaults();
    appearance.debugVarReaderOverride = null;
    appearance.debugVarWriterOverride = null;
  });

  testWidgets(
      'Together default and 影仓 cinema DSL follow global background mode',
      (tester) async {
    final packages = [
      const DeepAppPackage(
          id: 'together-room',
          name: '一起听看',
          version: 1,
          entryPage: 'home',
          pages: {}),
      const DeepAppPackage(
        id: 'ysc-vod-matrix',
        name: '影仓',
        version: 1,
        entryPage: 'home',
        styleRecipe: DeepStyleRecipe(preset: 'cinema'),
        pages: {},
      ),
    ];
    tester.binding.platformDispatcher.platformBrightnessTestValue =
        Brightness.dark;
    addTearDown(
        tester.binding.platformDispatcher.clearPlatformBrightnessTestValue);

    for (final pkg in packages) {
      await appearance.setThemeModePref(AppThemeModePref.light);
      await tester.pumpWidget(_appearanceRoot(appearance, _renderer(pkg)));
      await tester.pumpAndSettle();
      _expectCinemaTheme(tester, Brightness.light);

      await appearance.setThemeModePref(AppThemeModePref.dark);
      await tester.pumpAndSettle();
      _expectCinemaTheme(tester, Brightness.dark);

      await appearance.setThemeModePref(AppThemeModePref.auto);
      await tester.pumpAndSettle();
      _expectCinemaTheme(tester, Brightness.dark);
    }
  });

  testWidgets('cinema sidebar uses the current semantic text colors',
      (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await appearance.setThemeModePref(AppThemeModePref.light);
    await tester.pumpWidget(_appearanceRoot(
      appearance,
      DslCinemaThemeScope(
        enabled: true,
        child: Scaffold(
          body: DslCinemaSidebar(
            categories: const [
              {'value': 'home', 'label': '首页'}
            ],
            activeCategory: 'home',
            topSafe: 0,
            isTv: false,
            focusNodes: [focus],
            onFocusRightStage: () {},
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(tester.widget<Text>(find.text('首页')).style?.color,
        AppTheme.buildLightTheme(appearance.accentColor).colorScheme.onSurface);
    await appearance.setThemeModePref(AppThemeModePref.dark);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text('首页')).style?.color,
        AppTheme.buildDarkTheme(appearance.accentColor).colorScheme.onSurface);
  });
}

Widget _appearanceRoot(AppearanceConfigService appearance, Widget child) =>
    AnimatedBuilder(
      animation: appearance,
      builder: (context, _) => MaterialApp(
        theme: AppTheme.buildLightTheme(appearance.accentColor),
        darkTheme: AppTheme.buildDarkTheme(appearance.accentColor),
        themeMode: appearance.themeMode,
        home: child,
      ),
    );

Widget _renderer(DeepAppPackage pkg) => Scaffold(
      body: DeepPageRenderer(
        pkg: pkg,
        root: const DeepNodeDefinition(id: 'root', type: 'Page'),
        state: const {},
        onTriggerActions: (_, {item, index, event}) {},
      ),
    );

void _expectCinemaTheme(WidgetTester tester, Brightness brightness) {
  final scopeFinder = find.byType(DslCinemaThemeScope);
  expect(tester.widget<DslCinemaThemeScope>(scopeFinder).enabled, isTrue);
  final themeFinder =
      find.descendant(of: scopeFinder, matching: find.byType(Theme)).first;
  final theme = tester.widget<Theme>(themeFinder).data;
  final host = brightness == Brightness.dark
      ? AppTheme.buildDarkTheme(AppearanceConfigService.instance.accentColor)
      : AppTheme.buildLightTheme(AppearanceConfigService.instance.accentColor);
  expect(theme.brightness, brightness);
  expect(theme.scaffoldBackgroundColor, host.scaffoldBackgroundColor);
  expect(theme.colorScheme.surface, host.scaffoldBackgroundColor);
  expect(theme.cardColor, host.cardColor);
  expect(theme.colorScheme.surfaceContainerHighest, host.cardColor);
  expect(theme.dividerColor, host.colorScheme.outlineVariant);
  expect(theme.colorScheme.onSurface, host.colorScheme.onSurface);
  expect(SystemUiStyleHelper.overlayStyle(brightness).statusBarIconBrightness,
      brightness == Brightness.dark ? Brightness.light : Brightness.dark);
}
