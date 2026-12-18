import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/guide/feature_guide_anchor_registry.dart';
import 'package:deepcloud_mobile/core/guide/feature_guide_models.dart';
import 'package:deepcloud_mobile/core/guide/feature_guide_scripts.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/rule_import_dialog.dart';
import 'package:deepcloud_mobile/presentation/pages/rules_manager_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _filePickerChannel =
    MethodChannel('miguelruivo.flutter.plugins.filepicker');
final _sampleRule = HikerRule(
    id: 'import-menu-rule', title: '测试规则', url: 'https://example.com');

Future<Database> _openInMemoryTestDb() =>
    databaseFactoryFfiNoIsolate.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
          version: 8, onCreate: DatabaseSchemaMigrator.createDB),
    );

Widget _dialogHarness() => MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => RuleImportDialog.showImportDialog(
              context: context,
              onReloadRules: () async {},
              autofocusInput: false,
            ),
            child: const Text('打开口令导入'),
          ),
        ),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database rawDb;
  final pickerCalls = <String>[];
  String? clipboardText;
  Object? clipboardFailure;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    rawDb = await _openInMemoryTestDb();
    AppDatabase.instance.setDatabaseForTesting(rawDb);
    DeviceProfile.overrideMode = FormFactorOverride.phone;
    pickerCalls.clear();
    clipboardText = null;
    clipboardFailure = null;
    messenger.setMockMethodCallHandler(_filePickerChannel, (call) async {
      pickerCalls.add(call.method);
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        if (clipboardFailure != null) throw clipboardFailure!;
        return {'text': clipboardText};
      }
      return null;
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(_filePickerChannel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    DeviceProfile.overrideMode = FormFactorOverride.auto;
    AppDatabase.instance.setDatabaseForTesting(null);
    await rawDb.close();
  });

  testWidgets('管理页加号与更多菜单均能启动文件导入和目录扫描', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
        MaterialApp(home: RulesManagerPage(initialRules: [_sampleRule])));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('新建与导入'));
    await tester.pumpAndSettle();
    expect(find.text('导入文件/备份包'), findsOneWidget);
    expect(find.text('扫描本地脚本目录'), findsOneWidget);
    await tester.tap(find.text('导入文件/备份包'));
    await tester.pumpAndSettle();
    expect(pickerCalls, contains('any'));

    await tester.tap(find.byTooltip('新建与导入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫描本地脚本目录'));
    await tester.pumpAndSettle();
    expect(pickerCalls, contains('dir'));

    await tester.tap(find.byTooltip('更多管理与工具'));
    await tester.pumpAndSettle();
    expect(find.text('导入文件/备份包'), findsOneWidget);
    expect(find.text('扫描本地脚本目录'), findsOneWidget);
    await tester.tap(find.text('导入文件/备份包'));
    await tester.pumpAndSettle();
    expect(pickerCalls.where((method) => method == 'any'), hasLength(2));

    await tester.tap(find.byTooltip('更多管理与工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫描本地脚本目录'));
    await tester.pumpAndSettle();
    expect(pickerCalls.where((method) => method == 'dir'), hasLength(2));
  });

  testWidgets('口令弹窗只显示输入框内剪贴板图标，成功粘贴后光标停在末尾', (tester) async {
    clipboardText = 'clipboard command';
    await tester.pumpWidget(_dialogHarness());
    await tester.tap(find.text('打开口令导入'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('粘贴剪贴板'), findsOneWidget);
    expect(find.text('导入文件/备份包'), findsNothing);
    expect(find.text('扫描本地脚本目录'), findsNothing);
    expect(find.text('粘贴剪贴板'), findsNothing);
    await tester.tap(find.byTooltip('粘贴剪贴板'));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, clipboardText);
    expect(field.controller!.selection,
        TextSelection.collapsed(offset: clipboardText!.length));
    expect(field.focusNode!.hasFocus, isTrue);
  });

  testWidgets('剪贴板为空时保留已有输入并提示用户', (tester) async {
    await _openDialogWithExistingText(tester);
    await tester.tap(find.byTooltip('粘贴剪贴板'));
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'keep this text');
    expect(find.textContaining('未读取到剪贴板文本'), findsOneWidget);
  });

  testWidgets('剪贴板读取失败时保留已有输入并提示用户', (tester) async {
    clipboardFailure = PlatformException(code: 'clipboard_read_failed');
    await _openDialogWithExistingText(tester);
    await tester.tap(find.byTooltip('粘贴剪贴板'));
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'keep this text');
    expect(find.textContaining('未读取到剪贴板文本'), findsOneWidget);
  });

  test('导入引导与菜单布局同步，剪贴板步骤锚定输入框图标', () {
    final steps = FeatureGuideScripts.stepsForChapter(
      GuideChapter.importGuide,
      isOfflineOnly: true,
      hasActiveRules: true,
    );
    final addMenu =
        steps.singleWhere((step) => step.id == 'import_manager_add');
    final paste = steps.singleWhere((step) => step.id == 'import_dialog_paste');

    expect(addMenu.description, contains('扫描本地脚本目录'));
    expect(paste.description, contains('剪贴板图标'));
    expect(paste.anchorId, FeatureGuideAnchors.ruleImportPasteBtn);
    expect(steps.any((step) => step.id == 'import_dialog_file'), isFalse);
  });
}

Future<void> _openDialogWithExistingText(WidgetTester tester) async {
  await tester.pumpWidget(_dialogHarness());
  await tester.tap(find.text('打开口令导入'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), 'keep this text');
}
