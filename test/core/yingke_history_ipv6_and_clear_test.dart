import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_history_favorite_bridge.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/toolkits/series_tracker_service.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_floating_toolbar.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_freeform_widgets.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Database db;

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

  test('1. 分组前缀 DeepApp (video:ysc-vod-matrix) 空 detail_url 历史行不再触发 IPv6 URI 解析崩溃且列表正常返回', () async {
    await AppDatabase.instance.insertOrUpdateRule(
      HikerRule(
        id: 'video:ysc-vod-matrix',
        title: '影视仓多源直连矩阵',
        url: 'deepapp://ysc-vod-matrix',
        type: 'deep_dsl',
        sourceJson: jsonEncode({
          'kind': 'DeepApp',
          'schemaVersion': '1.0',
          'engine': 'deep-dsl-v1',
          'app': {'id': 'ysc-vod-matrix', 'name': '影视仓多源直连矩阵', 'version': 3, 'entryPage': 'home'},
          'pages': {'home': {'title': '首页', 'targets': ['mobile'], 'root': {'id': 'r', 'type': 'Page', 'children': []}}},
        }),
      ),
    );
    await db.insert('hk_history', {
      'rule_title': '影视仓多源直连矩阵',
      'series_title': '凡人修仙传',
      'episode_title': '第1集',
      'detail_url': '',
      'video_url': 'https://cdn.example/fr.m3u8',
      'progress': 12,
      'duration': 1200,
      'update_time': DateTime.now().millisecondsSinceEpoch,
      'media_type': 'video',
    });
    await db.insert('hk_history', {
      'rule_title': '影客',
      'series_title': 'CCTV2财经',
      'episode_title': '直播',
      'detail_url': 'deepapp://biecuile-shell-template/detail?sourceId=tvbox_py_1&id=608807421&sourceType=tvbox_py&detailUrl=608807421',
      'video_url': 'http://live.example/cctv2.m3u8',
      'progress': 5,
      'duration': 0,
      'update_time': DateTime.now().millisecondsSinceEpoch + 100,
      'media_type': 'video',
    });

    final hist = await DslHistoryFavoriteBridge.loadHistoryForDsl('biecuile-shell-template');
    expect(hist.length, equals(2));
    expect(hist.first['title'], equals('CCTV2财经'));
    expect(hist.first['historyId'], isNotNull);
    final matrixRow = hist.firstWhere((e) => e['title'] == '凡人修仙传');
    expect(matrixRow['detailUri'].toString(), startsWith('deepapp://ysc-vod-matrix/detail?'));
  });

  test('2. 收藏 / 追更 / 历史均支持单条删除与全部清空，且同步写入删除墓碑', () async {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'biecuile-shell-template', 'name': '影客', 'version': 4, 'entryPage': 'home'},
      'pipelines': {
        'removeFavorite': {
          'steps': [
            {
              'op': 'hostQuery',
              'target': 'favorites',
              'action': 'remove',
              'returnList': true,
              'favoriteId': r'${params.favoriteId}',
              'detailUrl': r'${params.detailUrl}',
              'title': r'${params.title}',
            }
          ]
        },
        'clearFavorites': {
          'steps': [
            {'op': 'hostQuery', 'target': 'favorites', 'action': 'clear'}
          ]
        },
        'removeTracking': {
          'steps': [
            {
              'op': 'hostQuery',
              'target': 'toolkit',
              'toolkit': 'tracker',
              'action': 'remove',
              'returnList': true,
              'entryId': r'${params.entryId}',
              'itemId': r'${params.itemId}',
            }
          ]
        },
        'clearTracking': {
          'steps': [
            {'op': 'hostQuery', 'target': 'toolkit', 'toolkit': 'tracker', 'action': 'clear'}
          ]
        },
        'removeHistory': {
          'steps': [
            {
              'op': 'hostQuery',
              'target': 'history',
              'action': 'remove',
              'historyId': r'${params.historyId}',
              'detailUri': r'${params.detailUri}',
              'detailUrl': r'${params.detailUrl}',
              'title': r'${params.title}',
            }
          ]
        },
        'clearHistory': {
          'steps': [
            {'op': 'hostQuery', 'target': 'history', 'action': 'clear'}
          ]
        },
      },
      'pages': {'home': {'title': '影客', 'targets': ['mobile'], 'root': {'id': 'r', 'type': 'Page', 'children': []}}},
    });
    final exec = DslIsolateExecutor(dio: Dio());

    await AppDatabase.instance.addFavorite(id: 'fav1', ruleTitle: '影客', title: '片1', detailUrl: 'deepapp://biecuile-shell-template/detail?id=1');
    await AppDatabase.instance.addFavorite(id: 'fav2', ruleTitle: '影客', title: '片2', detailUrl: 'deepapp://biecuile-shell-template/detail?id=2');
    final remFav = await exec.execute(pkg, 'removeFavorite', {'params': {'favoriteId': 'fav1', 'detailUrl': '', 'title': '片1'}});
    expect((remFav.data as List).length, equals(1));
    final clrFav = await exec.execute(pkg, 'clearFavorites', const {});
    expect(clrFav.data, isEmpty);
    expect(await AppDatabase.instance.getAllFavorites(), isEmpty);

    await SeriesTrackerService.toggleTrack(sourceId: 's1', itemId: 't1', title: '追1');
    await SeriesTrackerService.toggleTrack(sourceId: 's1', itemId: 't2', title: '追2');
    final remTrack = await exec.execute(pkg, 'removeTracking', {'params': {'entryId': 's1::t1', 'itemId': 't1'}});
    expect((remTrack.data as List).length, equals(1));
    final clrTrack = await exec.execute(pkg, 'clearTracking', const {});
    expect(clrTrack.data, isEmpty);
    expect(await SeriesTrackerService.loadTracked(), isEmpty);

    await db.insert('hk_history', {
      'rule_title': '影客',
      'series_title': '历史1',
      'episode_title': '第1集',
      'detail_url': 'deepapp://biecuile-shell-template/detail?id=h1',
      'video_url': 'http://v/1.m3u8',
      'update_time': 1000,
    });
    await db.insert('hk_history', {
      'rule_title': '影客',
      'series_title': '历史2',
      'episode_title': '第1集',
      'detail_url': 'deepapp://biecuile-shell-template/detail?id=h2',
      'video_url': 'http://v/2.m3u8',
      'update_time': 2000,
    });
    final listBefore = await DslHistoryFavoriteBridge.loadHistoryForDsl('biecuile-shell-template');
    final h1Id = listBefore.firstWhere((e) => e['title'] == '历史1')['historyId'];
    final remHist = await exec.execute(pkg, 'removeHistory', {'params': {'historyId': h1Id, 'detailUri': '', 'detailUrl': '', 'title': '历史1'}});
    expect((remHist.data as List).length, equals(1));
    expect((remHist.data as List).single['title'], equals('历史2'));

    final clrHist = await exec.execute(pkg, 'clearHistory', const {});
    expect(clrHist.data, isEmpty);
    expect(await AppDatabase.instance.getHistoryList(limit: 20), isEmpty);
    final tombs = await db.query('hk_sync_tombstones');
    expect(tombs.isNotEmpty, isTrue);
  });

  testWidgets('3. DslEditorialMediaCard 挂载 onRemove 时渲染删除按钮并响应单条移除回调', (tester) async {
    var removedTitle = '';
    final cardNode = DeepNodeDefinition.fromJson({
      'id': 'hist_card',
      'type': 'MediaCard',
      'props': {'showCornerRibbon': false},
      'onClick': [{'type': 'toast', 'message': 'open'}],
      'onRemove': [{'type': 'fetchPipeline', 'pipeline': 'removeHistory'}],
    });
    final clearNode = DeepNodeDefinition.fromJson({
      'id': 'hist_clear_btn',
      'type': 'IconButton',
      'props': {'icon': 'delete', 'label': '清空'},
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              DslActionIconButton(
                node: clearNode,
                props: clearNode.props,
                variant: 'capsule',
                item: null,
                index: null,
                onTrigger: (_, {item, index, event}) {},
              ),
              SizedBox(
                width: 140,
                height: 220,
                child: DslEditorialMediaCard(
                  node: cardNode,
                  props: cardNode.props,
                  record: const {'id': '1', 'title': '待删除历史'},
                  index: 0,
                  onTrigger: (acts, {item, index, event}) {
                    if (acts.first['pipeline'] == 'removeHistory') {
                      removedTitle = '${item?['title']}';
                    }
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pump();
    expect(removedTitle, equals('待删除历史'));
  });
}
