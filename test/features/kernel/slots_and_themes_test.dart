import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/appearance_config_service.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/theme_contribution_bridge.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/kernel/kernel_slot_bar.dart';

void main() {
  setUp(() {
    ContributionRegistry.instance.resetAllForTest();
  });

  testWidgets('KernelSlotBar 支持 when 过滤、order 排序、禁用隔离与点击回调', (tester) async {
    final invoked = <String>[];
    ContributionRegistry.instance.registerDeepApp(DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'slot-ext', 'name': '插槽扩展', 'version': 1, 'entryPage': 'home'},
      'contributes': {
        'slots': [
          {'id': 'b2', 'slot': 'player.controlBar', 'label': '后置按钮', 'when': "mediaType == 'video'", 'order': 20},
          {'id': 'b1', 'slot': 'player.controlBar', 'label': '前置按钮', 'when': "mediaType == 'video'", 'order': 10},
          {'id': 'b3', 'slot': 'player.controlBar', 'label': '文档专属', 'when': "mediaType == 'document'", 'order': 5},
        ],
      },
      'pages': {'home': {'title': 'h', 'root': {'id': 'r', 'type': 'Page'}}},
    }));

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: KernelSlotBar(
          slotName: 'player.controlBar',
          evalContext: const {'mediaType': 'video'},
          onInvokeSlot: (s) => invoked.add(s.id),
        ),
      ),
    ));

    expect(find.text('前置按钮'), findsOneWidget);
    expect(find.text('后置按钮'), findsOneWidget);
    expect(find.text('文档专属'), findsNothing);

    await tester.tap(find.text('前置按钮'));
    expect(invoked, ['b1']);

    ContributionRegistry.instance.extensions.setSlotEnabled('slot-ext::b1', false);
    ContributionRegistry.instance.notifyListeners();
    await tester.pump();
    expect(find.text('前置按钮'), findsNothing);
    expect(find.text('后置按钮'), findsOneWidget);
  });

  test('两层样式反哺：新装皮肤包绝不静默覆写全局外观，变体模板正确继承宿主令牌', () async {
    final mem = <String, String>{};
    final appCfg = AppearanceConfigService.instance;
    appCfg.debugVarReaderOverride = (k) async => mem[k];
    appCfg.debugVarWriterOverride = (k, v) async => mem[k] = v;
    await appCfg.resetDefaults();

    ContributionRegistry.instance.registerDeepApp(DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'skin-pack', 'name': '皮肤包', 'version': 1, 'entryPage': 'home'},
      'contributes': {
        'themes': [
          {
            'id': 'sunset-skin',
            'name': '落日余晖',
            'layer': 'skin-tokens',
            'tokens': {'mode': 'dark', '--primary': '#e11d48'},
          },
          {
            'id': 'compact-bar',
            'name': '紧凑底栏',
            'layer': 'slot-template',
            'target': 'player.controlBar',
            'template': {'gap': 6},
          },
        ],
      },
      'pages': {'home': {'title': 'h', 'root': {'id': 'r', 'type': 'Page'}}},
    }));

    // 安装后全局设置不被篡改
    expect(appCfg.themeModePref, AppThemeModePref.auto);
    expect(appCfg.accentColorValue, AppearanceConfigService.defaultAccentColorValue);

    final skins = ThemeContributionBridge.listAvailableSkins();
    expect(skins.length, 1);
    await ThemeContributionBridge.applyContributedSkin(skins.first.uniqueKey, appearance: appCfg);
    expect(appCfg.themeModePref, AppThemeModePref.dark);
    expect(appCfg.accentColorValue, 0xFFE11D48);

    ContributionRegistry.instance.extensions.setVariantThemeEnabled('skin-pack::compact-bar', true);
    final variants = ThemeContributionBridge.listEnabledVariantsFor('player.controlBar');
    expect(variants.length, 1);
    final merged = ThemeContributionBridge.resolveVariantWithHostTokens(variants.first, appearance: appCfg);
    expect(merged['tokens']['--primary'], '#e11d48');
    expect(merged['tokens']['--mode'], 'dark');
  });
}
