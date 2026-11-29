import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/config/user_agreement_content.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/user_agreement_gate.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/user_agreement_dialog.dart';
import 'package:deepcloud_mobile/presentation/pages/sync_page.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final memStore = <String, String>{};

  setUpAll(() async {
    await AppDatabase.instance.database;
    await AppSettings.instance.init();
  });

  setUp(() {
    memStore.clear();
    AppSettings.debugVarWriterOverride = (k, v) async => memStore[k] = v;
  });

  tearDown(() async {
    DeviceProfile.overrideMode = FormFactorOverride.auto;
    await AppSettings.instance.setUserAgreementStateForTest(
      version: '',
      acceptedAt: '',
      persist: false,
    );
    AppSettings.debugVarWriterOverride = null;
  });

  test('acceptUserAgreement 将版本号与时间持久化至 SQLite 并在重新加载后保持生效', () async {
    AppSettings.debugVarWriterOverride = null;
    await AppSettings.instance.setUserAgreementStateForTest(version: '', acceptedAt: '');
    expect(AppSettings.instance.hasAcceptedUserAgreement, isFalse);

    await AppSettings.instance.acceptUserAgreement();

    final savedVersion = await AppDatabase.instance.getVar(AppSettings.keyUserAgreementAcceptedVersion);
    final savedAt = await AppDatabase.instance.getVar(AppSettings.keyUserAgreementAcceptedAt);
    expect(savedVersion, UserAgreementContent.version);
    expect(savedAt, isNotNull);
    expect(savedAt, isNotEmpty);

    await AppSettings.instance.setUserAgreementStateForTest(version: '', acceptedAt: '', persist: false);
    // 验证数据库读回仍一致
    expect(
      await AppDatabase.instance.getVar(AppSettings.keyUserAgreementAcceptedVersion),
      UserAgreementContent.version,
    );
    await AppSettings.instance.setUserAgreementStateForTest(version: '', acceptedAt: '');
  });

  testWidgets('首次安装未确认用户协议时 UserAgreementGate 阻断主界面且禁止返回绕过', (tester) async {
    await AppSettings.instance.setUserAgreementStateForTest(version: '', acceptedAt: '', persist: false);
    bool exited = false;

    await tester.pumpWidget(
      MaterialApp(
        home: UserAgreementGate(
          onExitApp: () => exited = true,
          child: const Scaffold(body: Center(child: Text('APP_MAIN_CONTENT'))),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('APP_MAIN_CONTENT'), findsNothing);
    expect(find.text(UserAgreementContent.title), findsOneWidget);
    expect(find.textContaining('纯白盒低代码编辑器'), findsOneWidget);
    expect(UserAgreementContent.toPlainText(), isNot(contains('DeepCloud')));
    expect(UserAgreementContent.toPlainText(), isNot(contains('视听')));
    expect(find.text('同意并继续'), findsOneWidget);
    expect(find.text('不同意并退出'), findsOneWidget);

    final popScope = tester.widget<PopScope>(find.byType(PopScope));
    expect(popScope.canPop, isFalse);

    await tester.tap(find.text('不同意并退出'));
    await tester.pumpAndSettle();
    expect(exited, isTrue);
    expect(AppSettings.instance.hasAcceptedUserAgreement, isFalse);
    expect(find.text('APP_MAIN_CONTENT'), findsNothing);
  });

  testWidgets('点击同意并继续后记录确认状态并立即放行进入主界面', (tester) async {
    await AppSettings.instance.setUserAgreementStateForTest(version: '', acceptedAt: '', persist: false);

    await tester.pumpWidget(
      const MaterialApp(
        home: UserAgreementGate(
          child: Scaffold(body: Center(child: Text('APP_MAIN_CONTENT'))),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('APP_MAIN_CONTENT'), findsNothing);
    await tester.tap(find.text('同意并继续'));
    await tester.pumpAndSettle();

    expect(find.text('APP_MAIN_CONTENT'), findsOneWidget);
    expect(AppSettings.instance.hasAcceptedUserAgreement, isTrue);
    expect(AppSettings.instance.acceptedUserAgreementVersion, UserAgreementContent.version);
    expect(memStore[AppSettings.keyUserAgreementAcceptedVersion], UserAgreementContent.version);
    expect(memStore[AppSettings.keyUserAgreementAcceptedAt], isNotEmpty);
  });

  testWidgets('设置页「关于与支持」展示用户协议入口并可点击打开详情弹窗', (tester) async {
    await AppSettings.instance.acceptUserAgreement();

    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: Size(1280, 900)),
          child: SyncPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final tileFinder = find.text(UserAgreementContent.title);
    await tester.scrollUntilVisible(tileFinder, 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();

    expect(tileFinder, findsOneWidget);
    expect(find.text('v${UserAgreementContent.version} 已同意'), findsOneWidget);

    final focusableTile = find.ancestor(of: tileFinder, matching: find.byType(TvFocusable));
    expect(focusableTile, findsOneWidget);

    await tester.tap(tileFinder);
    await tester.pumpAndSettle();

    expect(find.byType(UserAgreementDialog), findsOneWidget);
    expect(find.textContaining('软件定位与低代码编辑器声明'), findsOneWidget);
    expect(find.text('复制协议'), findsOneWidget);
    expect(find.text('我已了解'), findsOneWidget);

    await tester.tap(find.text('我已了解'));
    await tester.pumpAndSettle();
    expect(find.byType(UserAgreementDialog), findsNothing);

    await tester.pump(const Duration(seconds: 11));
  });
}
