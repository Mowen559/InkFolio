import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/util/cache_manager_service.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/pages/sync_page.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUpAll(() async {
    await AppDatabase.instance.database;
    await AppSettings.instance.init();
  });

  tearDown(() {
    DeviceProfile.overrideMode = FormFactorOverride.auto;
  });

  Widget createTestWidget() {
    return MaterialApp(
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
        useMaterial3: true,
      ),
      home: const MediaQuery(
        data: MediaQueryData(
          size: Size(1920, 1080),
          navigationMode: NavigationMode.directional,
        ),
        child: SyncPage(),
      ),
    );
  }

  testWidgets('TV 模式下 SyncPage 所有导航卡片与开关卡片均包装为 TvFocusable，获焦具有高对比度视觉反馈', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    DeviceProfile.overrideMode = FormFactorOverride.tv;

    await tester.pumpWidget(createTestWidget());
    await tester.pumpAndSettle();

    // 1. 验证标题与所有卡片均已渲染
    expect(find.text('多端协同与中枢设置'), findsOneWidget);
    expect(find.text('云端通行证'), findsOneWidget);
    expect(find.text('WebDAV 私有时光机'), findsOneWidget);
    expect(find.text('规则仓库与订阅源'), findsOneWidget);
    expect(find.text('局域网极速互传'), findsOneWidget);
    expect(find.text('隐藏小程序自带搜索框'), findsOneWidget);

    // 2. 验证 TvFocusable 实例数量（至少 5 个卡片包装器）
    final focusableFinders = find.byType(TvFocusable);
    expect(focusableFinders, findsAtLeastNWidgets(5));

    // 3. 验证通过遥控器获取焦点后具有鲜明的视觉反馈
    final firstCard = focusableFinders.first;
    final focusNode = tester.widget<Focus>(
      find.descendant(of: firstCard, matching: find.byType(Focus)).first,
    ).focusNode;

    expect(focusNode, isNotNull);
    focusNode!.requestFocus();
    await tester.pumpAndSettle();

    expect(focusNode.hasFocus, isTrue);

    // 验证获焦后的容器 Container 具有背景高亮与 2.5px 主色边框
    final containers = tester.widgetList<Container>(
      find.descendant(of: firstCard, matching: find.byType(Container)),
    );

    final cardContainer = containers.firstWhere(
      (c) => c.decoration is BoxDecoration && (c.decoration as BoxDecoration).border != null,
    );

    final boxDecoration = cardContainer.decoration as BoxDecoration;
    expect(boxDecoration.border, isNotNull);
    final border = boxDecoration.border as Border;
    expect(border.top.width, 2.5);
    expect(boxDecoration.color, isNotNull);
  });

  testWidgets('TV 模式下选中【隐藏小程序自带搜索框】卡片并按遥控器 OK / Enter 键，可直接反转开关状态', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    DeviceProfile.overrideMode = FormFactorOverride.tv;

    // 先重置为 true
    await AppSettings.instance.setHideRuleSearchInput(true);
    expect(AppSettings.instance.hideRuleSearchInput, isTrue);

    await tester.pumpWidget(createTestWidget());
    await tester.pumpAndSettle();

    // 查找开关卡片对应的 TvFocusable
    final switchCardFinder = find.ancestor(
      of: find.text('隐藏小程序自带搜索框'),
      matching: find.byType(TvFocusable),
    );
    expect(switchCardFinder, findsOneWidget);

    final switchFocusNode = tester.widget<Focus>(
      find.descendant(of: switchCardFinder, matching: find.byType(Focus)).first,
    ).focusNode;

    expect(switchFocusNode, isNotNull);
    switchFocusNode!.requestFocus();
    await tester.pumpAndSettle();
    expect(switchFocusNode.hasFocus, isTrue);

    // 模拟遥控器按【Enter】确定键
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    // 验证配置已反转为 false
    expect(AppSettings.instance.hideRuleSearchInput, isFalse);

    // 再次按【Select】键
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();

    // 验证配置再次反转回 true
    expect(AppSettings.instance.hideRuleSearchInput, isTrue);

    // 耗尽 sqflite 内部连接空闲计时器 (10s)
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('手机窄屏(390x844)存储与缓存管理分组卡片无溢出且桌面端过滤系统公共临时目录', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    DeviceProfile.overrideMode = FormFactorOverride.phone;

    expect(CacheManagerService.isAppOwnedTempEntry('deepcloud_cache_1'), isTrue);
    expect(CacheManagerService.isAppOwnedTempEntry('webdav_zip_restore_abc'), isTrue);
    expect(CacheManagerService.isAppOwnedTempEntry('ChromeInstaller_123'), isFalse);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple), useMaterial3: true),
        home: const SyncPage(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.dragUntilVisible(
      find.text('存储与缓存管理'),
      find.byType(ListView),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();

    expect(find.text('存储与缓存管理'), findsOneWidget);
    expect(find.text('备份与规则包导入'), findsOneWidget);
    expect(find.text('全量备份导出'), findsOneWidget);
    expect(find.text('存储占用与清理'), findsOneWidget);
    expect(find.text('离线下载与媒体库'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
