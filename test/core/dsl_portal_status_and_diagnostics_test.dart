import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_federation_engine.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_http_failover.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_portal_status_helper.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_preview_page.dart';

class _StubHttpClientAdapter implements HttpClientAdapter {
  final int statusCode;
  final String bodyText;

  _StubHttpClientAdapter({required this.statusCode, required this.bodyText});

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      bodyText,
      statusCode,
      headers: {Headers.contentTypeHeader: ['text/plain']},
    );
  }

  @override
  void close({bool force = false}) {}
}

DeepAppPackage _buildPkg({
  String id = 'demo-app',
  Map<String, dynamic> pipelines = const {},
  Map<String, dynamic> state = const {},
  List<Map<String, dynamic>> onLoad = const [],
  Map<String, dynamic>? root,
}) {
  return DeepAppPackage.fromJson({
    'kind': 'DeepApp',
    'schemaVersion': '1.0',
    'engine': 'deep-dsl-v1',
    'app': {'id': id, 'name': '示例', 'version': 1, 'entryPage': 'home'},
    'pipelines': pipelines,
    'pages': {
      'home': {
        'title': '首页',
        'targets': ['mobile'],
        'state': state,
        'onLoad': onLoad,
        'root': root ?? {'id': 'r', 'type': 'Page', 'children': []},
      }
    },
  });
}

Future<void> _pumpUntilFound(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) return;
  }
}

void main() {
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    DslIsolateExecutor.evictAllForTest();
    db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 1, onCreate: DatabaseSchemaMigrator.createDB),
    );
    await DatabaseSchemaMigrator.ensureTableColumns(db);
    AppDatabase.instance.setDatabaseForTesting(db);
  });

  tearDown(() async {
    AppDatabase.instance.setDatabaseForTesting(null);
    await db.close();
  });

  test('DslHttpFailover emits categorized diagnostics when all candidates fail', () async {
    String? diag;
    final res = await DslHttpFailover.execute(
      dio: Dio(),
      appId: 'test-app',
      step: {'url': 'https://a.invalid/api', 'expectJson': true},
      customHttpAdapter: (_) async => (status: 403, body: '<html>Forbidden</html>', finalUrl: 'https://a.invalid/api'),
      onDiagnostic: (d) => diag = d,
    );
    expect(res.status, equals(403));
    expect(diag, contains('HTTP 403'));

    String? timeoutDiag;
    await expectLater(
      () => DslHttpFailover.execute(
        dio: Dio(),
        appId: 'test-app',
        step: {'url': 'https://t.invalid/api'},
        customHttpAdapter: (_) async => throw TimeoutException('request timeout'),
        onDiagnostic: (d) => timeoutDiag = d,
      ),
      throwsA(isA<TimeoutException>()),
    );
    expect(timeoutDiag, contains('超时'));
  });

  test('DslFederationEngine emits ALL_SOURCES_FAILED only when every source fails', () async {
    String? diagAllFail;
    final emptyRes = await DslFederationEngine.runFederateStep(
      dio: Dio(),
      appId: 'fed-app',
      stepCtx: const {},
      rawStep: {
        'mode': 'list',
        'sources': [
          {'id': 's1', 'url': 'https://s1.invalid/list'},
          {'id': 's2', 'url': 'https://s2.invalid/list'},
        ],
        'extract': {'type': 'json', 'root': 'list', 'fields': {'title': 'title'}},
      },
      customHttpAdapter: (_) async => (status: 502, body: '', finalUrl: 'https://s1.invalid/list'),
      onDiagnostic: (d) => diagAllFail = d,
    );
    expect(emptyRes, isEmpty);
    expect(diagAllFail, startsWith('ALL_SOURCES_FAILED:'));

    String? diagValidEmpty;
    final validRes = await DslFederationEngine.runFederateStep(
      dio: Dio(),
      appId: 'fed-app',
      stepCtx: const {},
      rawStep: {
        'mode': 'list',
        'sources': [
          {'id': 's1', 'url': 'https://s1.invalid/list'},
        ],
        'extract': {'type': 'json', 'root': 'list', 'fields': {'title': 'title'}},
      },
      customHttpAdapter: (_) async => (status: 200, body: '{"list":[]}', finalUrl: 'https://s1.invalid/list'),
      onDiagnostic: (d) => diagValidEmpty = d,
    );
    expect(validRes, isEmpty);
    expect(diagValidEmpty, isNull);
  });

  test('DslIsolateExecutor preserves silent HTTP failure across trailing local hostQuery and clears on success', () async {
    final pkg = _buildPkg(
      pipelines: {
        'fetchFeed': {
          'steps': [
            {'op': 'http', 'url': 'https://vod.invalid/api', 'expectJson': true},
            {'op': 'jsonExtract', 'root': 'list', 'fields': {'title': 'title'}},
          ]
        },
        'loadFavorites': {
          'steps': [
            {'op': 'hostQuery', 'target': 'favorites', 'action': 'list'}
          ]
        },
      },
    );
    final exec = DslIsolateExecutor(
      dio: Dio(),
      capabilityPolicy: DslCapabilityPolicy(prompt: (_, __, ___) async => true),
    );
    final failOut = await exec.execute(
      pkg,
      'fetchFeed',
      const {},
      customHttpAdapter: (_) async => (status: 403, body: 'Blocked', finalUrl: 'https://vod.invalid/api'),
    );
    expect(failOut.data, isEmpty);
    expect(failOut.failureDiagnostic, contains('HTTP 403'));
    expect(exec.lastFailureDiagnostic, contains('HTTP 403'));

    // Trailing local hostQuery should not overwrite upstream network failure diagnostic.
    await exec.execute(pkg, 'loadFavorites', const {});
    expect(exec.lastFailureDiagnostic, contains('HTTP 403'));

    // Subsequent successful external pipeline clears diagnostic.
    final okOut = await exec.execute(
      pkg,
      'fetchFeed',
      const {},
      customHttpAdapter: (_) async => (status: 200, body: '{"list":[{"title":"剧集A"}]}', finalUrl: 'https://vod.invalid/api'),
    );
    expect(okOut.failureDiagnostic, isNull);
    expect(exec.lastFailureDiagnostic, isNull);
  });

  test('DslPortalStatusHelper exempts WebEmbed, local-only onLoad, nested lists, and self error handlers', () {
    final webPkg = _buildPkg(
      pipelines: {
        'initBrowser': {
          'steps': [
            {'op': 'hostQuery', 'target': 'appPrefs', 'action': 'get'}
          ]
        }
      },
      onLoad: [
        {'type': 'fetchPipeline', 'pipeline': 'initBrowser', 'assignTo': 'state.prefs'}
      ],
      root: {
        'id': 'page',
        'type': 'Page',
        'children': [
          {'id': 'wv', 'type': 'WebEmbed', 'props': {'url': 'https://example.com'}}
        ],
      },
    );
    expect(
      DslPortalStatusHelper.shouldShowEmptyPortalPill(
        pkg: webPkg,
        pageDef: webPkg.mobilePages['home']!,
        state: const {'bookmarks': []},
        loading: false,
      ),
      isFalse,
    );

    final nestedPkg = _buildPkg(
      pipelines: {
        'fetchFeed': {
          'steps': [
            {'op': 'http', 'url': 'https://vod.invalid/api'}
          ]
        }
      },
      onLoad: [
        {'type': 'fetchPipeline', 'pipeline': 'fetchFeed', 'assignTo': 'state.feed'}
      ],
    );
    expect(
      DslPortalStatusHelper.shouldShowEmptyPortalPill(
        pkg: nestedPkg,
        pageDef: nestedPkg.mobilePages['home']!,
        state: const {
          'feed': {
            'items': [
              {'title': 'Item 1'}
            ]
          }
        },
        loading: false,
      ),
      isFalse,
    );

    final selfErrorPkg = _buildPkg(
      pipelines: {
        'fetchFeed': {
          'steps': [
            {'op': 'http', 'url': 'https://vod.invalid/api'}
          ]
        }
      },
      onLoad: [
        {'type': 'fetchPipeline', 'pipeline': 'fetchFeed', 'assignTo': 'state.items', 'errorTo': 'state.err'}
      ],
    );
    expect(
      DslPortalStatusHelper.shouldShowEmptyPortalPill(
        pkg: selfErrorPkg,
        pageDef: selfErrorPkg.mobilePages['home']!,
        state: const {'items': []},
        loading: false,
      ),
      isFalse,
    );
  });

  testWidgets('DslEmbeddedPortalView suppresses pill on nested state pages and shows HTTP failure diagnostic', (tester) async {
    final nestedPkgJson = {
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'nested-demo', 'name': '嵌套演示', 'version': 1, 'entryPage': 'home'},
      'pipelines': {
        'loadNested': {
          'steps': [
            {
              'op': 'hostQuery',
              'target': 'static',
              'value': {
                'items': [
                  {'id': '1', 'title': '嵌套条目'}
                ]
              }
            }
          ]
        }
      },
      'pages': {
        'home': {
          'title': '嵌套演示',
          'targets': ['mobile'],
          'state': {'feed': {'items': []}},
          'onLoad': [
            {'type': 'fetchPipeline', 'pipeline': 'loadNested', 'assignTo': 'state.feed'}
          ],
          'root': {
            'id': 'root_page',
            'type': 'Page',
            'children': [
              {'id': 'list', 'type': 'DataList', 'bind': r'${state.feed.items}'}
            ]
          }
        }
      },
    };

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DslEmbeddedPortalView(sourceJson: jsonEncode(nestedPkgJson)))));
    await _pumpUntilFound(tester, find.text('嵌套条目'));

    expect(find.text('嵌套条目'), findsOneWidget);
    expect(find.text('重试'), findsNothing);

    final stubDio = Dio()..httpClientAdapter = _StubHttpClientAdapter(statusCode: 403, bodyText: 'Forbidden');
    final exec = DslIsolateExecutor(
      dio: stubDio,
      capabilityPolicy: DslCapabilityPolicy(prompt: (_, __, ___) async => true),
    );
    final blockedPkgJson = {
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'blocked-demo', 'name': '受阻演示', 'version': 1, 'entryPage': 'home'},
      'pipelines': {
        'loadHome': {
          'steps': [
            {'op': 'http', 'url': 'https://blocked.invalid/api', 'expectJson': true},
            {'op': 'jsonExtract', 'root': 'list', 'fields': {'title': 'title'}},
          ]
        }
      },
      'pages': {
        'home': {
          'title': '受阻演示',
          'targets': ['mobile'],
          'state': {'items': []},
          'onLoad': [
            {'type': 'fetchPipeline', 'pipeline': 'loadHome', 'assignTo': 'state.items'}
          ],
          'root': {
            'id': 'root_page',
            'type': 'Page',
            'children': [
              {'id': 'list', 'type': 'DataList', 'bind': r'${state.items}'}
            ]
          }
        }
      },
    };

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DslEmbeddedPortalView(
            key: const ValueKey('blocked-portal'),
            sourceJson: jsonEncode(blockedPkgJson),
            customExecutor: exec,
          ),
        ),
      ),
    );
    await _pumpUntilFound(tester, find.text('重试'));

    expect(exec.lastFailureDiagnostic, contains('HTTP 403'));
    expect(find.textContaining('HTTP 403'), findsOneWidget);
    expect(find.textContaining('重新导入规则包'), findsNothing);
    expect(find.text('重试'), findsOneWidget);
  });
}
