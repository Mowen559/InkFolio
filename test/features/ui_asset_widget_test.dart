import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/ui_assets/ui_asset_catalog.dart';
import 'package:deepcloud_mobile/core/ui_assets/ui_asset_data.dart';
import 'package:deepcloud_mobile/core/ui_assets/ui_asset_query.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/components/image/hiker_builtin_icons.dart';

void main() {
  test('原生表单明确不支持，不以空白页面作为渲染成功', () {
    final a = UiAssetQuery.run(
        UiAssetCatalog(), {'assetId': 'block:submit-form'})['asset'];
    expect(a['support']['flutter-windows']['implementation'], 'unsupported');
    expect(a['support']['android']['implementation'], 'unsupported');
  });
  testWidgets('U06 19个公共图标均有真实Material绑定且别名一致', (tester) async {
    final icons = UiAssetData.generated['icons'] as List;
    expect(HikerBuiltinIcons.supportedIds, icons.map((i) => i['id']).toSet());
    for (final icon in icons) {
      await tester.pumpWidget(MaterialApp(
          home: SizedBox(
              width: 64,
              height: 64,
              child: HikerBuiltinIcons.tryBuild(
                  'hiker://images/${icon['aliases'][0]}'))));
      expect(find.byType(Icon), findsOneWidget);
      expect(tester.widget<Icon>(find.byType(Icon)).icon,
          isNot(Icons.apps_rounded));
    }
  });
  for (final id in ['block:poster-grid', 'recipe:editorial']) {
    testWidgets('U14/U20 原生组件实际渲染及空态：$id', (tester) async {
      final a = UiAssetQuery.run(UiAssetCatalog(), {'assetId': id})['asset'];
      final root = Map<String, dynamic>.from(a['preview']['node'] as Map),
          state = Map<String, dynamic>.from(a['preview']['state'] as Map);
      final raw = {
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'app': {
          'id': 'native-assets',
          'name': '原生资产',
          'version': 1,
          'entryPage': 'home'
        },
        'styleRecipe': a['recipe'] ?? {'preset': 'editorial'},
        'pages': {
          'home': {'root': root, 'state': state}
        }
      };
      final pkg = DeepAppPackage.fromJson(raw);
      Future<void> render(Map<String, dynamic> values) async {
        await tester.pumpWidget(MaterialApp(
            home: Scaffold(
                body: DeepPageRenderer(
                    pkg: pkg,
                    root: DeepNodeDefinition.fromJson(root),
                    state: values,
                    hasMore: false,
                    onTriggerActions: (acts, {item, index, event}) {}))));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await render(state);
      expect(find.textContaining('示例作品'), findsWidgets);
      await render({...state, 'items': []});
    });
  }
}
