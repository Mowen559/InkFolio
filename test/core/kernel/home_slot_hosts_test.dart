import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/slot_mount_models.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_shell_window_bar.dart';
import 'package:deepcloud_mobile/presentation/kernel/home_slot_hosts.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_minus_one_drawer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    ContributionRegistry.instance.extensions.clearAllForTest();
    UserSlotMountStore.instance.resetForTest();
  });

  tearDown(() {
    ContributionRegistry.instance.extensions.clearAllForTest();
    UserSlotMountStore.instance.resetForTest();
  });

  testWidgets('HomeSurfaceSlotHost renders fallback cleanly with zero extra switcher bar', (tester) async {
    ContributionRegistry.instance.extensions.setUserMounts([
      const ContributedSlotDescriptor(
        id: 'pin_browser',
        providerId: 'browser-workbench-v3',
        slot: 'home.surface',
        label: '墨海浏览器',
        carrier: 'dsl',
        target: {'appId': 'browser-workbench-v3', 'entryPage': 'home'},
      ),
    ]);
    ContributionRegistry.instance.extensions.setActiveHomeSurface('browser-workbench-v3::pin_browser');

    final rules = [
      HikerRule(
        id: 'deepapp_browser-workbench-v3',
        title: '墨海浏览器',
        url: 'deepapp://browser-workbench-v3',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeSurfaceSlotHost(rules: rules, fallback: const Text('BrowserNativeHome')),
        ),
      ),
    );
    expect(find.text('BrowserNativeHome'), findsOneWidget);
    expect(find.text('默认主页'), findsNothing);
  });

  test('activeHomeSurface is single-select mutually exclusive and round-trips in assembly', () {
    final ext = ContributionRegistry.instance.extensions;
    ext.setUserMounts([
      const ContributedSlotDescriptor(id: 'h1', providerId: 'a', slot: 'home.surface', label: 'A'),
      const ContributedSlotDescriptor(id: 'h2', providerId: 'b', slot: 'home.surface', label: 'B'),
    ]);

    ext.setActiveHomeSurface('a::h1');
    expect(ext.resolveActiveHomeSurface()?.uniqueKey, 'a::h1');

    ext.setActiveHomeSurface('b::h2');
    expect(ext.resolveActiveHomeSurface()?.uniqueKey, 'b::h2');

    final exported = ext.exportAssembly();
    ext.clearAllForTest();
    ext.setUserMounts([
      const ContributedSlotDescriptor(id: 'h1', providerId: 'a', slot: 'home.surface', label: 'A'),
      const ContributedSlotDescriptor(id: 'h2', providerId: 'b', slot: 'home.surface', label: 'B'),
    ]);
    ext.importAssembly(exported);
    expect(ext.activeHomeSurfaceKey, 'b::h2');
    expect(ext.resolveActiveHomeSurface()?.label, 'B');

    ext.setSlotEnabled('b::h2', false);
    expect(ext.activeHomeSurfaceKey, isNull);
  });

  testWidgets('mobile back navigation returns to configured home surface rule before exit prompt', (tester) async {
    var returnedHome = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: ElevatedButton(
              onPressed: () {
                HomeMinusOneDrawer.handleBackNavigation(
                  ctx,
                  didPop: false,
                  isMinusOneOpen: false,
                  closeMinusOne: () {},
                  currentNavIndex: 0,
                  resetToHome: () {},
                  canPopStack: false,
                  tryInlinePlayerBack: () => false,
                  popFrame: () {},
                  tryReturnToHomeSurface: () {
                    returnedHome = true;
                    return true;
                  },
                  lastPopTime: null,
                );
              },
              child: const Text('Back'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Back'));
    await tester.pump();
    expect(returnedHome, isTrue);
    expect(find.byType(SnackBar), findsNothing);
  });

  test('resolveActiveHomeSurfaceRule matches installed rule and ignores webBundle', () {
    final ext = ContributionRegistry.instance.extensions;
    final rules = [
      HikerRule(
        id: 'deepapp_browser-workbench-v3',
        title: '墨海浏览器',
        url: 'deepapp://browser-workbench-v3',
      ),
    ];
    ext.setUserMounts([
      const ContributedSlotDescriptor(
        id: 'b',
        providerId: 'browser-workbench-v3',
        slot: 'home.surface',
        label: '墨海浏览器',
        carrier: 'dsl',
        target: {'appId': 'browser-workbench-v3'},
      ),
      const ContributedSlotDescriptor(
        id: 'w',
        providerId: 'my.bundle',
        slot: 'home.surface',
        label: '前端包',
        carrier: 'webBundle',
      ),
    ]);

    ext.setActiveHomeSurface('browser-workbench-v3::b');
    expect(resolveActiveHomeSurfaceRule(rules)?.id, 'deepapp_browser-workbench-v3');

    ext.setActiveHomeSurface('my.bundle::w');
    expect(resolveActiveHomeSurfaceRule(rules), isNull);
  });

  test('resolveActiveHomeSurfaceRule resolves providerId during cold start before syncContributions', () {
    final ext = ContributionRegistry.instance.extensions;
    final rules = [
      HikerRule(
        id: 'deepapp_browser-workbench-v3',
        title: '墨海浏览器',
        url: 'deepapp://browser-workbench-v3',
      ),
    ];

    // Simulate cold start: slots NOT yet populated by syncContributions()
    ext.setActiveHomeSurface('browser-workbench-v3::browser_home_surface');
    expect(ext.allRegisteredSlots, isEmpty);
    expect(resolveActiveHomeSurfaceRule(rules)?.id, 'deepapp_browser-workbench-v3');

    // Older assembly snapshot without activeHomeSurface key must not wipe it
    ext.importAssembly(const {'disabledSlots': [], 'slotOrder': {}});
    expect(ext.activeHomeSurfaceKey, 'browser-workbench-v3::browser_home_surface');

    // Clearing home surface returns null so home falls back to recent/last active rule
    ext.setActiveHomeSurface(null);
    expect(resolveActiveHomeSurfaceRule(rules), isNull);
  });

  testWidgets('HomeSurfaceSlotHost switches active rule immediately when home.surface changes at runtime', (tester) async {
    final ext = ContributionRegistry.instance.extensions;
    ext.setUserMounts([
      const ContributedSlotDescriptor(
        id: 'browser_home_surface',
        providerId: 'browser-workbench-v3',
        slot: 'home.surface',
        label: '墨海浏览器',
        carrier: 'dsl',
        target: {'appId': 'browser-workbench-v3', 'entryPage': 'home'},
      ),
    ]);
    final rules = [
      HikerRule(id: 'tool:biecuile-shell-template', title: '影客', url: 'deepapp://biecuile-shell-template'),
      HikerRule(id: 'deepapp_browser-workbench-v3', title: '墨海浏览器', url: 'deepapp://browser-workbench-v3'),
    ];
    final switchedIds = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeSurfaceSlotHost(
            rules: rules,
            currentRuleId: 'tool:biecuile-shell-template',
            onSwitchRule: (rule) => switchedIds.add(rule.id),
            fallback: const Text('CurrentHome'),
          ),
        ),
      ),
    );
    expect(switchedIds, isEmpty);

    ext.setActiveHomeSurface('browser-workbench-v3::browser_home_surface');
    ContributionRegistry.instance.notifyContributionChanged();
    await tester.pumpAndSettle();

    expect(switchedIds, ['deepapp_browser-workbench-v3']);
  });

  testWidgets('viewport quark browser package counts as appShell and DslShellWindowBar avoids blocking top bar clicks', (tester) async {
    final browserPkg = DeepAppPackage.fromJson({
      'kind': 'deepcloud-app',
      'schemaVersion': 3,
      'app': {'id': 'browser-workbench-v3', 'name': '墨海浏览器', 'entryPage': 'home'},
      'styleRecipe': {'preset': 'editorial', 'brandAccent': 'ocean', 'surfaceMode': 'paper'},
      'pages': {
        'home': {
          'title': '墨海浏览器',
          'root': {
            'id': 'bw_root',
            'type': 'Page',
            'children': [
              {'id': 'mainBrowser', 'type': 'WebEmbed', 'props': {'chrome': 'quark', 'url': 'about:blank'}},
            ],
          },
        },
      },
    });
    expect(browserPkg.isViewportBrowserShell, isTrue);
    expect(browserPkg.isAppShell, isTrue);

    var leftTapped = false;
    var drawerTapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 50,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(onPressed: () => leftTapped = true, child: const Text('AddrBar')),
                ),
              ),
              DslShellWindowBar(
                enableDragBar: false,
                top: 7,
                onOpenRuleDrawer: () => drawerTapped = true,
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.text('AddrBar'));
    await tester.pump();
    expect(leftTapped, isTrue);

    await tester.tap(find.byIcon(Icons.apps_rounded));
    await tester.pump();
    expect(drawerTapped, isTrue);
  });

  test('resolveSidebarDynamicSlots merges sidebar.panel and sidebar.nav deduplicated and sorted', () {
    ContributionRegistry.instance.extensions.setUserMounts([
      const ContributedSlotDescriptor(id: 'nav1', providerId: 'ext-a', slot: 'sidebar.nav', label: 'NavA', order: 5),
      const ContributedSlotDescriptor(id: 'panel1', providerId: 'ext-b', slot: 'sidebar.panel', label: 'PanelB', order: 15),
      const ContributedSlotDescriptor(id: 'panel1', providerId: 'ext-b', slot: 'sidebar.nav', label: 'PanelBDup', order: 1),
    ]);

    final merged = resolveSidebarDynamicSlots();
    expect(merged.map((e) => e.uniqueKey).toList(), ['ext-a::nav1', 'ext-b::panel1']);
  });
}
