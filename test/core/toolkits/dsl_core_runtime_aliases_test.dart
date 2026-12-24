import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_core_runtime_aliases.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';

DeepAppPackage _makePkg({
  required String id,
  dynamic replaces,
  required Map<String, List<Map<String, dynamic>>> pipelines,
  required Set<String> pages,
}) {
  return DeepAppPackage.fromJson({
    'kind': 'DeepApp',
    'schemaVersion': '1.0',
    'engine': 'deep-dsl-v1',
    if (replaces != null) 'replaces': replaces,
    'app': {'id': id, 'name': id, 'version': 1, 'entryPage': 'home'},
    'pipelines': pipelines,
    'pages': {
      for (final p in pages)
        p: {
          'title': p,
          'root': {'id': '${p}_root', 'type': 'Page', 'children': []},
        },
    },
  });
}

void main() {
  tearDown(() => ContributionRegistry.instance.resetAllForTest());

  test('parses object map and list shorthand replaces declarations purely from DSL', () {
    final mapPkg = _makePkg(
      id: 'any-merged-base',
      replaces: {
        'old-source-a': {'pipelinePrefix': 'a_', 'pagePrefix': 'a_'},
        'old-source-b': {'pipelinePrefix': 'b_', 'pagePrefix': 'b_'},
      },
      pipelines: {
        'a_importSubscription': [],
        'b_importSubscription': [],
        'a_resolveCatalogStage': [],
      },
      pages: {'home', 'a_settings', 'b_home'},
    );

    expect(
      DslCoreRuntimeAliases.resolvePipelineName(mapPkg, 'old-source-a', 'importSubscription'),
      'a_importSubscription',
    );
    expect(
      DslCoreRuntimeAliases.resolvePipelineName(mapPkg, 'old-source-b', 'importSubscription'),
      'b_importSubscription',
    );
    expect(
      DslCoreRuntimeAliases.resolvePageName(mapPkg, 'old-source-a', 'settings'),
      'a_settings',
    );
    expect(
      DslCoreRuntimeAliases.resolvePageName(mapPkg, 'old-source-b', ''),
      'b_home',
    );

    final listPkg = _makePkg(
      id: 'renamed-base',
      replaces: ['legacy-pkg'],
      pipelines: {'run': []},
      pages: {'home'},
    );
    expect(listPkg.replaces.containsKey('legacy-pkg'), isTrue);
    expect(
      DslCoreRuntimeAliases.resolvePipelineName(listPkg, 'legacy-pkg', 'run'),
      'run',
    );
  });

  test('ContributionRegistry resolves active replacement dynamically', () {
    final reg = ContributionRegistry.instance;
    final merged = _makePkg(
      id: 'custom-runtime-bundle',
      replaces: {
        'legacy-alpha': {'pipelinePrefix': 'alpha_', 'pagePrefix': 'alpha_'},
      },
      pipelines: {'alpha_probe': []},
      pages: {'home', 'alpha_home'},
    );
    reg.registerDeepApp(merged);
    expect(reg.findActiveReplacementId('legacy-alpha'), 'custom-runtime-bundle');
    expect(reg.findActiveReplacementId('unclaimed-beta'), isNull);
  });

  test('leaves original names untouched when package does not declare replaces for caller', () {
    final legacy = _makePkg(
      id: 'legacy-source',
      pipelines: {'importSubscription': []},
      pages: {'home'},
    );
    expect(
      DslCoreRuntimeAliases.resolvePipelineName(legacy, 'legacy-source', 'importSubscription'),
      'importSubscription',
    );
    expect(
      DslCoreRuntimeAliases.resolvePageName(legacy, 'legacy-source', 'home'),
      'home',
    );
  });
}
