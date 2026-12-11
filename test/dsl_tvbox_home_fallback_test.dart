import 'dart:convert';
import 'dart:io';

import 'package:deepcloud_mobile/core/dsl/dsl_action_condition_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_expression_and_extractors.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolated_script.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('toolkit-tvbox-live-hub v6 and biecuile-shell-template v13 fallback contracts work end-to-end', () async {
    final hubFile = File('../deepcloud-rules/rules/tool/toolkit-tvbox-live-hub/rule.json');
    final shellFile = File('../deepcloud-rules/rules/tool/biecuile-shell-template/rule.json');
    if (!hubFile.existsSync() || !shellFile.existsSync()) {
      return;
    }

    final hubJson = jsonDecode(hubFile.readAsStringSync()) as Map<String, dynamic>;
    final shellJson = jsonDecode(shellFile.readAsStringSync()) as Map<String, dynamic>;
    final hubPkg = DeepAppPackage.fromJson(hubJson);
    final shellPkg = DeepAppPackage.fromJson(shellJson);

    expect(hubPkg.version, greaterThanOrEqualTo(6));
    expect(shellPkg.version, greaterThanOrEqualTo(13));
    expect(hubPkg.pipelines.containsKey('resolveJarStage'), isTrue);
    expect(hubPkg.pipelines.containsKey('resolveJarEmptyListFallback'), isTrue);
    expect(hubPkg.pipelines.containsKey('resolveJarCategoryFallback'), isTrue);
    expect(hubPkg.functions.containsKey('inspectJarHomeResult'), isTrue);
    expect(hubPkg.functions.containsKey('inspectHomeVideoResult'), isTrue);
    expect(shellPkg.functions.containsKey('filterPlayableSources'), isTrue);

    // Verify DslActionConditionHelper matches step outputs from inspectJarHomeResult / inspectHomeVideoResult
    expect(
      DslActionConditionHelper.matches(
        {'value': r'${response.data.needHomeFallback}', 'eq': 'true'},
        {
          'response': {
            'data': {'ok': true, 'data': '{}', 'needHomeFallback': true, 'firstTid': '1'},
          },
        },
      ),
      isTrue,
    );
    expect(
      DslActionConditionHelper.matches(
        {'value': r'${response.data.needCatFallback}', 'eq': 'true'},
        {
          'response': {
            'data': {'ok': false, 'needCatFallback': true},
          },
        },
      ),
      isTrue,
    );
    expect(
      DslExpressionAndExtractors.evaluate(
        {
          'category': r'${params.firstTid}',
          'page': r'${params.page}',
        },
        {
          'params': {'firstTid': '217', 'page': '1'},
        },
      ),
      {'category': '217', 'page': '1'},
    );

    // Verify full QuickJS execution through DslIsolateExecutor on inspectJarHomeResult -> normalizeCatalogResult
    if (!DslIsolatedScript.supported) return;
    final exec = DslIsolateExecutor();
    final testPkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'dslContract': 'v2',
      'app': {'id': 'hub-fn-verify', 'name': 'Verify', 'version': 1, 'entryPage': 'home'},
      'functions': hubJson['functions'],
      'pipelines': {
        'checkFallback': {
          'steps': [
            {
              'op': 'callFunction',
              'fn': 'inspectJarHomeResult',
              'params': {'entry': r'${params.entry}', 'stage': 'list', 'step': const {'category': ''}},
            },
          ],
        },
        'normalizePlay': {
          'steps': [
            {
              'op': 'callFunction',
              'fn': 'normalizeCatalogResult',
              'params': {'entry': r'${params.entry}', 'stage': 'play', 'step': const {}},
            },
          ],
        },
      },
      'pages': {
        'home': {'title': 'H', 'root': {'id': 'r', 'type': 'Page'}},
      },
    });

    final entry = {'id': 'tvbox_jar_1', 'kind': 'tvbox_jar', 'baseUrl': 'csp_WexAppV7Guard'};
    final fbOut = await exec.execute(
      testPkg,
      'checkFallback',
      {
        'input': {
          'ok': true,
          'data': jsonEncode({
            'class': [
              {'type_id': '1', 'type_name': '电影'},
            ],
          }),
        },
        'params': {'entry': entry},
        'state': const {},
        'route': const {},
      },
      bypassCache: true,
    );
    expect(fbOut.data, isA<Map>());
    expect((fbOut.data as Map)['needHomeFallback'], isTrue);
    expect((fbOut.data as Map)['firstTid'], '1');

    final playOut = await exec.execute(
      testPkg,
      'normalizePlay',
      {
        'input': {
          'ok': true,
          'data': jsonEncode({
            'url': ['1080P', 'https://cdn.example/video.mp4'],
            'header': jsonEncode({'User-Agent': 'UA-Test'}),
          }),
        },
        'params': {'entry': entry},
        'state': const {},
        'route': const {},
      },
      bypassCache: true,
    );
    expect(playOut.data, isA<Map>());
    expect((playOut.data as Map)['url'], 'https://cdn.example/video.mp4');
    expect((playOut.data as Map)['headers'], {'User-Agent': 'UA-Test'});
  });
}
