import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/config/workspace_mode_preferences.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_sidebar_checkin_bar.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_sidebar_profile_entry.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_sidebar_secondary_pane.dart';
import 'package:deepcloud_mobile/presentation/components/sidebar_visibility_policy.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/developer_workbench_tile.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/user_agreement_tile.dart';
import 'package:deepcloud_mobile/presentation/pages/sync_page.dart';

class _OkMockAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      jsonEncode({'code': '200', 'message': 'success', 'data': {}}),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final sampleRules = [
    HikerRule(id: 'r1', title: '极简影视', group: '影视', url: 'hiker://empty'),
  ];

  setUp(() {
    CloudAuthService.instance.dioForTesting = Dio()
      ..httpClientAdapter = _OkMockAdapter();
    WorkspaceModePreferences.instance.resetForTest(freeAssemblyMode: false);
    WorkspaceModePreferences.instance.debugReaderOverride = (_) async => null;
    WorkspaceModePreferences.instance.debugWriterOverride = (_, __) async {};
    CloudAuthService.instance.setSessionForTesting(
      loggedIn: false,
      offlineGuestMode: false,
      sessionHydrated: true,
    );
  });

  tearDown(() {
    WorkspaceModePreferences.instance.resetForTest(freeAssemblyMode: false);
    CloudAuthService.instance.setSessionForTesting(
      loggedIn: false,
      offlineGuestMode: false,
      sessionHydrated: true,
    );
    CloudAuthService.instance.dioForTesting = Dio();
  });

  group('SidebarVisibilityPolicy 纯策略单测', () {
    test('未登录未开开发者模式：广场常驻、开发者专区隐藏、签到条不可见', () {
      final state = resolveSidebarVisibility(
        isLoggedIn: false,
        isOfflineOnly: false,
        developerModeEnabled: false,
      );
      expect(state.tier, SidebarTier.localPure);
      expect(state.effectiveDeveloperMode, isFalse);
      expect(state.showProfileCard, isTrue);
      expect(state.showCheckinBar, isFalse);
      expect(state.showShareEntry, isTrue);
      expect(state.showDeveloperSection, isFalse);
      expect(
        resolveEffectiveSidebarSection(SidebarNavSection.capabilities, state),
        SidebarNavSection.history,
      );
      expect(
        resolveEffectiveSidebarSection(SidebarNavSection.share, state),
        SidebarNavSection.share,
      );
      expect(
        resolveEffectiveSidebarSection(SidebarNavSection.sponsor, state),
        SidebarNavSection.history,
      );
    });

    test('未登录开启开发者模式仍解锁开发者专区（退出登录不再导致侧栏条目流失）', () {
      final state = resolveSidebarVisibility(
        isLoggedIn: false,
        isOfflineOnly: false,
        developerModeEnabled: true,
      );
      expect(state.tier, SidebarTier.developer);
      expect(state.effectiveDeveloperMode, isTrue);
      expect(state.showShareEntry, isTrue);
      expect(state.showDeveloperSection, isTrue);
      expect(
        resolveEffectiveSidebarSection(SidebarNavSection.capabilities, state),
        SidebarNavSection.capabilities,
      );
      expect(
        resolveEffectiveSidebarSection(SidebarNavSection.sources, state),
        SidebarNavSection.sources,
      );
    });

    test('已登录普通用户解锁广场与签到条，但隐藏开发者专区', () {
      final state = resolveSidebarVisibility(
        isLoggedIn: true,
        isOfflineOnly: false,
        developerModeEnabled: false,
      );
      expect(state.tier, SidebarTier.cloudStandard);
      expect(state.showProfileCard, isTrue);
      expect(state.showCheckinBar, isTrue);
      expect(state.showShareEntry, isTrue);
      expect(state.showDeveloperSection, isFalse);
      expect(
        resolveEffectiveSidebarSection(SidebarNavSection.share, state),
        SidebarNavSection.share,
      );
      expect(
        resolveEffectiveSidebarSection(SidebarNavSection.more, state),
        SidebarNavSection.history,
      );
    });

    test('已登录且开启开发者模式解锁完整开发者专区', () {
      final state = resolveSidebarVisibility(
        isLoggedIn: true,
        isOfflineOnly: false,
        developerModeEnabled: true,
      );
      expect(state.tier, SidebarTier.developer);
      expect(state.showDeveloperSection, isTrue);
      expect(
        resolveEffectiveSidebarSection(SidebarNavSection.sources, state),
        SidebarNavSection.sources,
      );
    });
  });

  group('HikerAccordionSidebar 三阶可见性与状态流转', () {
    Widget buildSidebar() => MaterialApp(
          home: Scaffold(
            body: HikerAccordionSidebar(
              rules: sampleRules,
              currentRule: null,
              onSelectRule: (_) {},
              onRefreshRules: () {},
              onOpenImport: () {},
              onOpenSettings: () {},
              onClose: () {},
            ),
          ),
        );

    testWidgets('未登录纯净态广场常驻、隐藏签到条与开发者入口，底部收敛帮助/设置/收起',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(buildSidebar());
      await tester.pumpAndSettle();

      expect(find.byType(HikerSidebarProfileEntry), findsOneWidget);
      expect(find.byType(HikerSidebarCheckinBar), findsNothing);
      expect(find.byKey(const ValueKey('sidebar_nav_history')), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_nav_apps')), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_nav_downloads')), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_nav_share')), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_group_developer')), findsNothing);
      expect(find.byKey(const ValueKey('sidebar_nav_capabilities')), findsNothing);
      expect(find.byKey(const ValueKey('sidebar_nav_sources')), findsNothing);
      expect(find.byKey(const ValueKey('sidebar_nav_slots')), findsNothing);
      expect(find.byKey(const ValueKey('sidebar_nav_more')), findsNothing);
      expect(find.byKey(const ValueKey('sidebar_nav_feedback')), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_nav_sponsor')), findsNothing);
      expect(find.byKey(const ValueKey('sidebar_community_bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_nav_guide')), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_nav_settings')), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_close_btn')), findsOneWidget);
    });

    testWidgets('登录后解锁广场与签到条；开启开发者模式解锁开发者专区；退出登录自动回退',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(buildSidebar());
      await tester.pumpAndSettle();

      // 1. 登录普通用户
      CloudAuthService.instance.setSessionForTesting(
        token: 'tok',
        userId: '1',
        username: 'alice',
        loggedIn: true,
        offlineGuestMode: false,
        notify: true,
      );
      await tester.pumpAndSettle();

      expect(find.byType(HikerSidebarCheckinBar), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_nav_share')), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_nav_feedback')), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_nav_sponsor')), findsNothing);
      expect(find.byKey(const ValueKey('sidebar_community_bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_group_developer')), findsNothing);
      expect(find.byKey(const ValueKey('sidebar_dev_mode_badge')), findsNothing);

      // 2. 开启开发者模式
      await WorkspaceModePreferences.instance.setDeveloperMode(true);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('sidebar_dev_mode_badge')), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_group_developer')), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_nav_capabilities')), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_nav_sources')), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_nav_slots')), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_nav_more')), findsOneWidget);

      // 切到工作台
      await tester.tap(find.byKey(const ValueKey('sidebar_nav_more')));
      await tester.pumpAndSettle();
      expect(find.text('开发者工作台'), findsOneWidget);

      // 3. 关闭开发者模式 -> 自动回退到「最近」且隐藏开发者专区
      await WorkspaceModePreferences.instance.setDeveloperMode(false);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('sidebar_group_developer')), findsNothing);
      expect(find.text('开发者工作台'), findsNothing);

      // 4. 普通用户可在「应用」右上角菜单访问失效检测与秘密空间
      await tester.tap(find.byKey(const ValueKey('sidebar_nav_apps')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sidebar_apps_manage_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sidebar_apps_menu_health_check')), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar_apps_menu_secret_space')), findsOneWidget);
    });
  });

  group('SyncPage 开发者模式强登录门禁与界面与扩展入口', () {
    testWidgets('未登录时 SyncPage 仍展示开发者模式开关，保留界面与扩展入口', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 860));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(const MaterialApp(home: SyncPage()));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('settings_workspace_extensions_tile')),
        250,
      );
      expect(
        find.byKey(const ValueKey('settings_workspace_extensions_tile')),
        findsOneWidget,
      );

      await tester.scrollUntilVisible(find.byType(UserAgreementTile), 250);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('settings_free_assembly_mode_switch')),
        250,
      );
      expect(find.byType(DeveloperWorkbenchTile), findsOneWidget);
    });

    testWidgets('已登录后 SyncPage 展示开发者模式开关，开启后才展开代码编译工作台',
        (tester) async {
      CloudAuthService.instance.setSessionForTesting(
        token: 'tok',
        userId: '1',
        username: 'dev',
        loggedIn: true,
        offlineGuestMode: false,
      );
      await tester.binding.setSurfaceSize(const Size(430, 860));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(const MaterialApp(home: SyncPage()));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.byType(DeveloperWorkbenchTile), 250);
      await tester.pumpAndSettle();

      expect(find.text('开发者模式'), findsOneWidget);
      expect(find.text('代码编译工作台 (IDE)'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('settings_free_assembly_mode_switch')));
      await tester.pumpAndSettle();

      expect(find.text('代码编译工作台 (IDE)'), findsOneWidget);
    });
  });
}
