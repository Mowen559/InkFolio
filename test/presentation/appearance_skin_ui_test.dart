import 'dart:io';
import 'package:deepcloud_mobile/core/config/appearance_config_service.dart';
import 'package:deepcloud_mobile/core/market/os_file_open_coordinator.dart';
import 'package:deepcloud_mobile/core/theme/dcskin_adapter.dart';
import 'package:deepcloud_mobile/core/theme/local_skin_library_service.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/appearance_settings_sheet.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/appearance_skin_sections.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final service = AppearanceConfigService.instance;
  final library = LocalSkinLibraryService.instance;
  final memStore = <String, String>{};

  setUp(() async {
    memStore.clear();
    service.debugVarReaderOverride = (key) async => memStore[key];
    service.debugVarWriterOverride = (key, value) async => memStore[key] = value;
    library.debugVarReaderOverride = (key) async => memStore[key];
    library.debugVarWriterOverride = (key, value) async => memStore[key] = value;
    await library.clear();
    await service.resetDefaults();
  });

  tearDown(() async {
    OsFileOpenCoordinator.instance.dcSkinImportOverride = null;
    await library.clear();
    await service.resetDefaults();
    service.debugVarReaderOverride = null;
    service.debugVarWriterOverride = null;
    library.debugVarReaderOverride = null;
    library.debugVarWriterOverride = null;
  });

  testWidgets('AppearanceSettingsSheet renders 17 skins, 4+3 sections, and pureTextGuard badge', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: AppearanceSettingsTile())),
      ),
    );
    await tester.tap(find.text('外观与主题'));
    await tester.pumpAndSettle();

    expect(find.text('典藏高定主题'), findsOneWidget);
    expect(find.text('春日和煦'), findsOneWidget);
    expect(find.text('冬日风雪'), findsOneWidget);
    expect(find.text('水墨丹青'), findsOneWidget);
    expect(find.text('东京夜蓝'), findsOneWidget);
    expect(kDeepSkinPresets.length, 21);
    expect(find.text('表面材质'), findsOneWidget);
    expect(find.text('通透'), findsOneWidget);
    expect(find.text('布局密度'), findsOneWidget);
    expect(find.text('控件质感'), findsOneWidget);
    expect(find.text('导入皮肤'), findsOneWidget);
    expect(find.text('导出皮肤'), findsOneWidget);

    await tester.ensureVisible(find.text('通透'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('通透'));
    await tester.pumpAndSettle();
    expect(service.surfaceMode, 'transparent');
    expect(find.text('文字对比保护'), findsOneWidget);
  });

  testWidgets('OsFileOpenCoordinator dispatches .dcskin to preview dialog and applies on confirm', (tester) async {
    final tempDir = Directory.systemTemp.createTempSync('dcskin_coord_');
    final dcskinFile = File('${tempDir.path}${Platform.pathSeparator}custom_theme.dcskin');
    dcskinFile.writeAsStringSync(
      '{"schemaVersion":"2.0.0","name":"星夜试炼","skin":"starry","primary":"#3B82F6","surface":"glass","surfaceOpacity":0.7,"density":"compact","buttonVariant":"glow","wallpaperDim":0.4}',
    );
    addTearDown(() => tempDir.deleteSync(recursive: true));

    late BuildContext capturedCtx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) {
            capturedCtx = ctx;
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    );

    final coordinator = OsFileOpenCoordinator.instance;
    final future = coordinator.dispatchFileForTesting(capturedCtx, dcskinFile.path);
    await tester.pumpAndSettle();

    expect(find.text('星夜试炼'), findsOneWidget);
    expect(find.text('应用皮肤'), findsOneWidget);

    await tester.tap(find.text('应用皮肤'));
    await tester.pumpAndSettle();
    await future;

    expect(service.skinId, 'starry');
    expect(service.surfaceMode, 'glass');
    expect(service.controlStyle, 'glow');
  });

  testWidgets('showDcSkinPreviewAndConfirmDialog rejects invalid .dcskin cleanly', (tester) async {
    late BuildContext capturedCtx;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) {
              capturedCtx = ctx;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    final result = await showDcSkinPreviewAndConfirmDialog(capturedCtx, rawJson: '{invalid}');
    expect(result, isFalse);
  });
}
