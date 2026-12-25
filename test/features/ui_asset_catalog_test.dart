import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/ui_assets/ui_asset_data.dart';
import 'package:deepcloud_mobile/core/ui_assets/ui_asset_catalog.dart';
import 'package:deepcloud_mobile/core/ui_assets/ui_asset_query.dart';
import 'package:deepcloud_mobile/core/rules/authoring/rule_content.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/core/rules/deep_app_rule_validator.dart';
import 'package:deepcloud_mobile/core/agent/host_capability_catalog.dart';
import 'package:deepcloud_mobile/core/agent/mcp_rule_dev_resources.dart';

void main() {
  final golden = jsonDecode(
      File('../packages/deep-page-dsl/__tests__/fixtures/ui-assets-golden.json')
          .readAsStringSync()) as Map;
  final reg = ContributionRegistry.instance;
  Map<String, dynamic> entry([String id = 'note']) => {
        'id': id,
        'kind': 'block',
        'title': '中立提示',
        'template': {
          'id': 'note',
          'type': 'Text',
          'props': {'text': '中立场景'}
        }
      };
  Map<String, dynamic> pkg(List entries, [int version = 1]) => {
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'app': {
          'id': 'scene-tools',
          'name': '场景工具',
          'version': version,
          'entryPage': 'home'
        },
        'pages': {
          'home': {
            'title': '首页',
            'root': {'id': 'home', 'type': 'Page'}
          }
        },
        'contributes': {'uiAssets': entries}
      };
  Matcher failure(String code) =>
      throwsA(isA<AuthoringFailure>().having((e) => e.code, 'code', code));
  setUp(reg.resetAllForTest);
  tearDown(reg.resetAllForTest);
  test('U01/U02 JS/Dart 126条目录和内容身份一致，无假证据', () {
    final c = UiAssetCatalog();
    expect(c.assets.length, 126);
    expect(c.version, golden['builtinVersion']);
    expect(UiAssetData.digest({'中文': '换行\r\n', 'n': 2}), golden['digest']);
    expect(c.assets.where((a) => a['kind'] == 'block').length, 24);
    expect(c.assets.where((a) => a['kind'] == 'icon').length, 19);
    expect(c.assets.every((a) => (a['evidence'] as List).isEmpty), true);
    expect(UiAssetQuery.run(c, {'query': '海报'})['total'], greaterThan(1));
  });
  test('U03/U04 精确详情、参数与未知项', () {
    final c = UiAssetCatalog();
    expect(() => UiAssetQuery.run(c, {'assetId': 'block:missing'}),
        failure('ASSET_NOT_FOUND'));
    final a =
        UiAssetQuery.run(c, {'assetId': 'block:poster-grid'})['asset'] as Map;
    expect(UiAssetData.validateParameters(a, {'columns': 'bad'}).first['code'],
        'PARAMETER_TYPE');
    expect(UiAssetData.validateParameters(a, {'unknown': true}).first['code'],
        'UNKNOWN_PARAMETER');
    a['title'] = 'edited';
    expect(UiAssetQuery.run(c, {'assetId': a['id']})['asset']['title'],
        isNot('edited'));
  });
  test('U05/U09 版本与平台筛选不捏造遥控器通过', () {
    final c = UiAssetCatalog();
    expect(
        () => UiAssetQuery.run(c, {'dslVersion': 'v3'})['total'],
        returnsNormally);
    expect(UiAssetQuery.run(c, {'dslVersion': 'v3'})['total'], greaterThan(0));
    expect(() => UiAssetQuery.run(c, {'dslVersion': 'v9'}),
        failure('ASSET_VERSION_UNSUPPORTED'));
    expect(
        UiAssetQuery.run(c, {
          'platform': 'android',
          'inputMode': 'remote',
          'verifiedOnly': true
        })['total'],
        0);
    expect(() => UiAssetQuery.run(c, {'verifiedOnly': true}),
        failure('INVALID_ARGS'));
    final a =
        UiAssetQuery.run(c, {'assetId': 'component:ProDataTable'})['asset'];
    expect(a['support']['android']['implementation'], 'fallback');
    expect(a['support']['android']['verification'], 'unverified');
  });
  test('U06 图标19项双端别名保持准确', () {
    expect(UiAssetData.icon('播放')?['id'], 'ic_play');
    expect(UiAssetData.icon('hiker://images/ic_play.png?x')?['id'], 'ic_play');
    expect(UiAssetData.icon('missing'), isNull);
    final a = UiAssetQuery.run(
        UiAssetCatalog(), {'assetId': 'icon:ic_play'})['asset'];
    expect(a['examples']['v1']['context'], 'hiker-image');
  });
  test('U10/U11 分页条件版本与预算', () {
    final c = UiAssetCatalog();
    final first = UiAssetQuery.run(c, {'limit': 3});
    final second =
        UiAssetQuery.run(c, {'cursor': first['nextCursor'], 'limit': 3});
    expect(second['summaries'][0]['id'], c.assets[3]['id']);
    expect(
        () =>
            UiAssetQuery.run(c, {'query': '变化', 'cursor': first['nextCursor']}),
        failure('ASSET_CURSOR_STALE'));
    expect(() => UiAssetQuery.run(c, {'cursor': 'broken'}),
        failure('ASSET_CURSOR_INVALID'));
    for (final arg in [
      {'limit': 51},
      {'limit': 0},
      {'query': 'x' * 201},
      {'platform': 'unknown'}
    ]) {
      expect(() => UiAssetQuery.run(c, arg), failure('INVALID_ARGS'));
    }
  });
  test('U21/U22 无重编译注册升级禁用卸载，目录身份同步', () async {
    final initial = UiAssetCatalog().version;
    reg.registerDeepApp(DeepAppPackage.fromJson(pkg([entry()])));
    final c = UiAssetCatalog(packages: reg.uiAssetPackages);
    expect(c.version, golden['providerVersion']);
    final asset = UiAssetQuery.run(
        c, {'assetId': 'provider:scene-tools:block:note'})['asset'];
    expect(asset, golden['providerAsset']);
    final snapshot = jsonEncode(asset);
    reg.registerDeepApp(DeepAppPackage.fromJson(pkg([entry()], 2)));
    expect(UiAssetCatalog(packages: reg.uiAssetPackages).version,
        isNot(c.version));
    await reg.setPackageEnabled('scene-tools', false);
    expect(UiAssetCatalog(packages: reg.uiAssetPackages).version, initial);
    await reg.setPackageEnabled('scene-tools', true);
    expect(UiAssetCatalog(packages: reg.uiAssetPackages).assets.length, 127);
    reg.unregisterPackage('scene-tools');
    expect(UiAssetCatalog(packages: reg.uiAssetPackages).version, initial);
    expect(jsonEncode(asset), snapshot);
  });
  test('U23/U24 缺依赖、循环、原生未知、执行代码仅阻断贡献', () {
    final cases = <String, List>{
      'ASSET_DEPENDENCY_MISSING': [
        {
          ...entry(),
          'template': {'type': 'AssetRef', 'asset': 'missing'}
        }
      ],
      'ASSET_DEPENDENCY_CYCLE': [
        {
          ...entry(),
          'template': {'type': 'AssetRef', 'asset': 'note'}
        }
      ],
      'ASSET_RENDERER_UNSUPPORTED': [
        {
          ...entry(),
          'template': {'type': 'NewNative'}
        }
      ],
      'ASSET_EXECUTABLE_REJECTED': [
        {
          ...entry(),
          'template': {
            'type': 'Text',
            'props': {'script': 'bad'}
          }
        }
      ],
      'ASSET_ID_CONFLICT': [entry(), entry()],
      'ASSET_PROVIDER_LIMIT': List.generate(65, (i) => entry('n$i')),
    };
    for (final e in cases.entries) {
      final c = UiAssetCatalog(packages: [pkg(e.value)]);
      expect(c.assets.length, 126);
      expect(c.diagnostics.any((d) => d['code'] == e.key), true, reason: e.key);
    }
    expect(DeepAppRuleValidator.validatePackageMap(pkg([entry()])).valid, true);
    expect(
        DeepAppRuleValidator.validatePackageMap(pkg([
          {
            ...entry(),
            'template': {'type': 'NewNative'}
          }
        ])).valid,
        false);
  });
  test('提供方深度、节点及展开体积预算不影响合法内建', () {
    final deep = List.generate(
        17,
        (i) => {
              ...entry('d$i'),
              'template': i == 16
                  ? {'type': 'Text'}
                  : {'type': 'AssetRef', 'asset': 'd${i + 1}'}
            });
    final wide = [
      {
        ...entry('wide'),
        'template': {
          'type': 'Column',
          'children': List.generate(512, (_) => {'type': 'Text'})
        }
      }
    ];
    final expanded = [
      {
        ...entry('base'),
        'template': {
          'type': 'Text',
          'props': {'text': List.filled(12000, 'x').join()}
        }
      },
      {
        ...entry('expanded'),
        'template': {
          'type': 'Column',
          'children': [
            {'type': 'AssetRef', 'asset': 'base'},
            {'type': 'AssetRef', 'asset': 'base'}
          ]
        }
      }
    ];
    for (final pair in [
      (deep, 'ASSET_DEPTH_LIMIT'),
      (wide, 'ASSET_NODE_LIMIT'),
      (expanded, 'ASSET_TOO_LARGE')
    ]) {
      final c = UiAssetCatalog(packages: [pkg(pair.$1)]);
      expect(
          c.assets.where((a) => a['source']['kind'] == 'builtin').length, 126);
      expect(c.diagnostics.any((d) => d['code'] == pair.$2), true,
          reason: pair.$2);
    }
  });
  test('输入支持与证据独立，过期证据不进入已验证结果', () {
    final c = UiAssetCatalog();
    final a = c.assets.firstWhere((a) => a['id'] == 'block:poster-grid');
    a['support']['web']['interaction']['remote'] = 'unsupported';
    expect(
        UiAssetQuery.run(c, {
          'query': 'poster-grid',
          'platform': 'web',
          'inputMode': 'remote'
        })['total'],
        0);
    a['evidence'] = [
      {
        'status': 'passed',
        'assetRevision': 'old',
        'platform': 'web',
        'inputMode': 'keyboard'
      }
    ];
    final args = {
      'platform': 'web',
      'inputMode': 'keyboard',
      'verifiedOnly': true
    };
    expect(UiAssetQuery.run(c, args)['total'], 0);
    a['evidence'][0]['assetRevision'] = a['assetRevision'];
    expect(UiAssetQuery.run(c, args)['total'], 1);
  });
  test('U12/U13/U18 旧字段保持、无安装也可查询，私有组件不公开', () {
    final old = HostCapabilityCatalog.query(category: 'ui');
    expect((old['uiBlocks'] as List).length, 24);
    expect(
        HostCapabilityCatalog.queryAssets({'assetKind': 'recipe'})['total'], 6);
    expect(
        McpRuleDevResources.readMarkdown('deepcloud://docs/ui-asset-catalog'),
        contains('ui-assets-v1'));
    final private = pkg([])
      ..['components'] = {
        'secret': {
          'root': {'type': 'Text'}
        }
      };
    expect(UiAssetCatalog(packages: [private]).assets.length, 126);
  });
}
