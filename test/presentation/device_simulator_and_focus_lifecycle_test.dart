import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/config/appearance_config_service.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_host_bridge.dart';
import 'package:deepcloud_mobile/core/player/floating_overlay_focus_bridge.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/main.dart' show rootNavigatorKey;
import 'package:deepcloud_mobile/presentation/components/device_simulator_wrapper.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_rule_picker_sheet.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/appearance_settings_sheet.dart';
import 'package:deepcloud_mobile/presentation/theme/app_theme.dart';
import 'package:deepcloud_mobile/presentation/theme/system_ui_style_helper.dart';

Future<void> _settle(WidgetTester tester, [int cycles = 2]) async {
  for (var c = 0; c < cycles; c++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database appDb;
  final service = AppearanceConfigService.instance;
  final memStore = <String, String>{};

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    appDb = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 8, onCreate: DatabaseSchemaMigrator.createDB),
    );
    AppDatabase.instance.setDatabaseForTesting(appDb);
  });

  tearDownAll(() async {
    AppDatabase.instance.setDatabaseForTesting(null);
    await appDb.close();
  });

  setUp(() async {
    memStore.clear();
    service.debugVarReaderOverride = (k) async => memStore[k];
    service.debugVarWriterOverride = (k, v) async => memStore[k] = v;
    DslHostBridge.debugLoadAppPrefsOverride = (_) async => <String, dynamic>{};
    await service.resetDefaults();
    DeviceProfile.overrideMode = FormFactorOverride.auto;
  });

  tearDown(() async {
    DeviceProfile.overrideMode = FormFactorOverride.auto;
    DslHostBridge.debugLoadAppPrefsOverride = null;
    await service.resetDefaults();
    service.debugVarReaderOverride = null;
    service.debugVarWriterOverride = null;
  });

  testWidgets('DeviceSimulatorWrapper preserves Navigator & InheritedWidgets across mode switches & reassemble',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final appearance = AppearanceConfigService.instance;
    await tester.pumpWidget(
      AnimatedBuilder(
        animation: appearance,
        builder: (context, _) {
          final accent = appearance.accentColor;
          return MaterialApp(
            navigatorKey: rootNavigatorKey,
            theme: AppTheme.buildLightTheme(accent),
            darkTheme: AppTheme.buildDarkTheme(accent),
            themeMode: appearance.themeMode,
            builder: (context, child) {
              final overlay = SystemUiStyleHelper.overlayStyle(
                Theme.of(context).brightness,
                statusBarMode: appearance.statusBarMode,
              );
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: overlay,
                child: DeviceSimulatorWrapper(
                  child: FloatingOverlayFocusHost(
                    navigatorChild: child ?? const SizedBox.shrink(),
                    overlays: const [],
                  ),
                ),
              );
            },
            home: const Scaffold(
              body: Center(child: AppearanceSettingsTile()),
            ),
          );
        },
      ),
    );
    await _settle(tester);

    await tester.tap(find.text('外观与主题'));
    await _settle(tester);

    for (final modeLabel in ['手机', '平板', '电视', 'PC端']) {
      final pill = find.textContaining(RegExp(r'PC端|手机|平板|电视')).last;
      await tester.tap(pill);
      await _settle(tester, 1);
      await tester.tap(find.text(modeLabel).last);
      await _settle(tester, 1);
      expect(tester.takeException(), isNull);
    }

    final f = tester.binding.reassembleApplication();
    await _settle(tester, 1);
    await f;

    await tester.tap(find.byTooltip('关闭'));
    await _settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
  });

  testWidgets('TvFocusable FocusNode swap & HomeRulePickerSheet -> DeepAppStudioGuideDialog preview are safe',
      (tester) async {
    final nodeA = FocusNode();
    final nodeB = FocusNode();
    addTearDown(() {
      nodeA.dispose();
      nodeB.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TvFocusable(focusNode: nodeA, onTap: () {}, child: const Text('NodeItem')),
        ),
      ),
    );
    nodeA.requestFocus();
    await tester.pump();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TvFocusable(focusNode: nodeB, onTap: () {}, child: const Text('NodeItem')),
        ),
      ),
    );
    nodeB.requestFocus();
    await tester.pump();
    expect(tester.takeException(), isNull);

    final deepRule = HikerRule(
      id: 'ysc-vod-matrix',
      title: '影视仓多源直连矩阵',
      url: 'hiker://empty',
      type: 'deep_app',
      sourceJson: jsonEncode({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'app': {'id': 'ysc-vod-matrix', 'name': '影视仓多源直连矩阵', 'entryPage': 'home'},
        'pages': {
          'home': {
            'title': '首页',
            'root': {'id': 'r', 'type': 'Page'},
          },
        },
      }),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => HomeRulePickerSheet.show(
                ctx,
                rules: [deepRule],
                currentRule: deepRule,
                onSelectRule: (_) {},
                onOpenRulesManager: () {},
              ),
              child: const Text('OpenPicker'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OpenPicker'));
    await _settle(tester);
    await tester.tap(find.byIcon(Icons.edit_outlined).first);
    await _settle(tester);
    await tester.tap(find.text('真机预览'));
    await _settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
  });
}
