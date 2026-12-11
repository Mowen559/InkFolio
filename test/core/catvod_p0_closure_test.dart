import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/engine/catvod/catvod_node_host_client.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_extended_toolkit_router.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';

const String _catVodClosureMockJs = r'''
const http = require('http');
exports.start = async function () {
  const srv = globalThis.catServerFactory((req, res) => {
    let body = '';
    req.on('data', (c) => (body += c));
    req.on('end', () => {
      res.setHeader('content-type', 'application/json; charset=utf-8');
      const data = body ? JSON.parse(body) : {};
      if (req.url === '/home') {
        const port = globalThis.catDartServerPort();
        const notify = http.request({
          host: '127.0.0.1',
          port,
          path: '/msg',
          method: 'POST',
          headers: { 'content-type': 'application/json' },
        });
        notify.end(JSON.stringify({ action: 'toast', message: '猫源已就绪', dartPort: port }));
        res.end(JSON.stringify({
          class: [{ type_id: 'tv', type_name: '剧集' }],
          filters: {
            tv: [{ key: 'area', name: '地区', value: [{ n: '全部', v: '' }, { n: '国产', v: '国产' }] }],
          },
          list: [{ vod_id: '100', vod_name: '首页剧集', vod_pic: '', vod_remarks: 'HD' }],
        }));
      } else if (req.url === '/category') {
        res.end(JSON.stringify({
          list: [
            {
              vod_id: '200',
              vod_name: '筛选:' + Boolean(data.filter) + ':' + ((data.filters && data.filters.area) || ''),
              vod_pic: '',
              vod_remarks: data.id,
            },
          ],
        }));
      } else if (req.url === '/play') {
        res.end(JSON.stringify({
          url: '/proxy?do=quark&id=' + encodeURIComponent(data.id || ''),
          parse: 0,
        }));
      } else {
        res.statusCode = 404;
        res.end('{}');
      }
    });
  });
  await new Promise((resolve) => srv.listen(0, '127.0.0.1', resolve));
};
''';

void main() {
  late Database db;
  late Directory tempRoot;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 1, onCreate: DatabaseSchemaMigrator.createDB),
    );
    await DatabaseSchemaMigrator.ensureTableColumns(db);
    AppDatabase.instance.setDatabaseForTesting(db);
    tempRoot = await Directory.systemTemp.createTemp('catvod_p0_closure_');
    CatVodNodeHostClient.instance.debugWorkingDirOverride = tempRoot.path;
  });

  tearDown(() async {
    CatVodNodeHostClient.hostEventDispatcher = null;
    await CatVodNodeHostClient.instance.dispose();
    CatVodNodeHostClient.instance.debugWorkingDirOverride = null;
    AppDatabase.instance.setDatabaseForTesting(null);
    await db.close();
    if (await tempRoot.exists()) {
      try {
        await tempRoot.delete(recursive: true);
      } catch (_) {}
    }
  });

  test('CatVod worker closes catDartServerPort events, category filters, and relative /proxy play URLs', () async {
    bool hasNode = true;
    try {
      final probe = await Process.run('node', ['--version'], runInShell: Platform.isWindows);
      hasNode = probe.exitCode == 0;
    } catch (_) {
      hasNode = false;
    }
    if (!hasNode) {
      markTestSkipped('Node.js not installed in test environment');
      return;
    }

    final catDir = Directory(p.join(tempRoot.path, 'mock_cat'))..createSync(recursive: true);
    await File(p.join(catDir.path, 'index.js')).writeAsString(_catVodClosureMockJs, flush: true);

    final events = <CatVodHostEvent>[];
    final toastSeen = Completer<CatVodHostEvent>();
    CatVodNodeHostClient.hostEventDispatcher = (evt) async {
      events.add(evt);
      if (evt.action == 'toast' && !toastSeen.isCompleted) toastSeen.complete(evt);
    };

    final entry = ToolkitResourceEntry(
      id: 'tvbox_cat_mock',
      kind: 'tvbox_cat',
      title: 'MockCat',
      baseUrl: catDir.path,
    );
    final dio = Dio();

    // 1. categories stage preserves per-category filters AND triggers toast via catDartServerPort
    final cats = await DslExtendedToolkitRouter.handleCatVodStage(
      entry,
      stage: 'categories',
      step: const {},
      dio: dio,
    ) as List;
    expect(CatVodNodeHostClient.instance.messagePort, greaterThan(0));
    final evt = await toastSeen.future.timeout(const Duration(seconds: 5));
    expect(evt.payload['message'], equals('猫源已就绪'));
    final tvCat = cats.whereType<Map>().firstWhere((c) => c['value'] == 'tv');
    expect(tvCat['filters'], isA<List>());

    // 2. list stage forwards filter: true + filters map
    final listItems = await DslExtendedToolkitRouter.handleCatVodStage(
      entry,
      stage: 'list',
      step: const {
        'category': 'tv',
        'page': 1,
        'filters': {'area': '国产'},
      },
      dio: dio,
    ) as List;
    expect(listItems.single['title'], equals('筛选:true:国产'));

    // 3. play stage normalizes relative /proxy URL against active worker loopback origin
    final playOut = await DslExtendedToolkitRouter.handleCatVodStage(
      entry,
      stage: 'play',
      step: const {'url': 'ep_99'},
      dio: dio,
    ) as Map;
    final workerBase = CatVodNodeHostClient.instance.workerBaseUrl(catDir.path);
    expect(workerBase, startsWith('http://127.0.0.1:'));
    expect(playOut['url'], equals('$workerBase/proxy?do=quark&id=ep_99'));

    // 4. Loopback /msg rejects forged token
    final badResp = await dio.post<dynamic>(
      'http://127.0.0.1:${CatVodNodeHostClient.instance.messagePort}/msg',
      options: Options(headers: {'content-type': 'application/json', 'x-token': 'forged'}, validateStatus: (_) => true),
      data: {'action': 'toast', 'message': 'bad'},
    );
    expect(badResp.statusCode, equals(403));
  });
}
