import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/slot_mount_models.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/kernel/home_slot_hosts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    ContributionRegistry.instance.unregisterPackage('test_fs_sidebar');
  });

  test('SlotPresentation.fromKey maps page and fullscreen to page', () {
    expect(SlotPresentation.fromKey('page'), SlotPresentation.page);
    expect(SlotPresentation.fromKey('fullscreen'), SlotPresentation.page);
    expect(SlotPresentation.fromKey('FULLSCREEN'), SlotPresentation.page);
    expect(SlotPresentation.fromKey('sidePanel'), SlotPresentation.sidePanel);
    expect(SlotPresentation.fromKey('unknown'), SlotPresentation.sidePanel);
  });

  test('isSidebarFullscreenSlot handles descriptor and target presentation', () {
    const pageSlot = ContributedSlotDescriptor(
      id: 's1',
      providerId: 'p1',
      slot: 'sidebar.panel',
      presentation: 'page',
    );
    const fsSlot = ContributedSlotDescriptor(
      id: 's2',
      providerId: 'p1',
      slot: 'sidebar.panel',
      presentation: 'fullscreen',
    );
    const targetFsSlot = ContributedSlotDescriptor(
      id: 's3',
      providerId: 'p1',
      slot: 'sidebar.panel',
      presentation: 'sidePanel',
      target: {'presentation': 'fullscreen'},
    );
    const panelSlot = ContributedSlotDescriptor(
      id: 's4',
      providerId: 'p1',
      slot: 'sidebar.panel',
    );
    expect(isSidebarFullscreenSlot(pageSlot), isTrue);
    expect(isSidebarFullscreenSlot(fsSlot), isTrue);
    expect(isSidebarFullscreenSlot(targetFsSlot), isTrue);
    expect(isSidebarFullscreenSlot(panelSlot), isFalse);
  });

  test('browser shell auto-registered sidebar.panel defaults to page presentation', () {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {
        'id': 'browser-workbench-test',
        'name': '墨海浏览器',
        'entryPage': 'home',
      },
      'pages': {
        'home': {
          'title': '首页',
          'root': {
            'id': 'r',
            'type': 'Page',
            'children': [
              {
                'id': 'w',
                'type': 'WebEmbed',
                'props': {'chrome': 'quark', 'url': 'about:blank'},
              },
            ],
          },
        },
      },
    });
    final bundle = ContributionBundle.fromDeepApp(pkg);
    final sidebarSlot = bundle.slots.firstWhere((s) => s.slot == 'sidebar.panel');
    expect(sidebarSlot.id, 'browser_sidebar_panel');
    expect(sidebarSlot.presentation, 'page');
    expect(isSidebarFullscreenSlot(sidebarSlot), isTrue);
  });

  testWidgets('clicking fullscreen hiker sidebar slot invokes onSelectRule and onClose', (tester) async {
    final rule = HikerRule(
      id: 'rule_browser_1',
      title: '测试浏览器',
      url: 'https://example.com',
      group: '工具',
    );
    ContributionRegistry.instance.registerBundle(
      const ContributionBundle(
        providerId: 'test_fs_sidebar',
        slots: [
          ContributedSlotDescriptor(
            id: 'fs_hiker',
            providerId: 'test_fs_sidebar',
            slot: 'sidebar.panel',
            label: '测试浏览器',
            carrier: 'hiker',
            presentation: 'page',
            target: {'ruleId': 'rule_browser_1'},
          ),
        ],
      ),
    );

    HikerRule? selected;
    var closed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 720,
            height: 600,
            child: HikerAccordionSidebar(
              rules: [rule],
              currentRule: null,
              onSelectRule: (r) => selected = r,
              onRefreshRules: () {},
              onOpenImport: () {},
              onClose: () => closed = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final tile = find.byKey(const ValueKey('sidebar_dyn_test_fs_sidebar::fs_hiker'));
    expect(tile, findsOneWidget);
    await tester.tap(tile);
    await tester.pumpAndSettle();

    expect(closed, isTrue);
    expect(selected?.id, 'rule_browser_1');
  });
}
