import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/engine/isolate/isolate_host_rpc_handler.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/multi_line_racing_engine.dart';
import 'package:deepcloud_mobile/core/sync/sync_storage_filter.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_detail_aggregation_helper.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_track_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<Database> openIsolatedDb() async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 9,
        singleInstance: false,
        onCreate: DatabaseSchemaMigrator.createDB,
        onOpen: DatabaseSchemaMigrator.onOpen,
      ),
    );
    AppDatabase.instance.setDatabaseForTesting(db);
    IsolateHostRpcHandler.clearRuleLookupCache();
    return db;
  }

  Future<void> closeIsolatedDb(Database db) async {
    await AppDatabase.instance.withLock(() async {});
    AppDatabase.instance.setDatabaseForTesting(null);
    await db.close();
  }

  tearDown(() {
    MultiLineRacingEngine.instance.debugResolveOverride = null;
    MultiLineRacingEngine.instance.debugHttpProbeOverride = null;
    IsolateHostRpcHandler.clearRuleLookupCache();
  });

  group('激活规则同步隔离与全量规则索引缓存', () {
    test('__system_active_rule_id__ 被严格隔离在本机，getAllRules 后正确暴露已加载规则标题集合', () async {
      final db = await openIsolatedDb();
      addTearDown(() => closeIsolatedDb(db));

      expect(SyncStorageFilter.isLocalOnlyStorageKey('__system_active_rule_id__'), isTrue);
      expect(AppDatabase.loadedRuleTitlesSnapshot, isNull);

      final ruleMino = HikerRule(
        id: 'rule_mino',
        title: 'MINO',
        url: 'hiker://empty',
        findRule: 'js: setResult([{ title: "剧集", url: "hiker://empty" }]);',
      );
      await AppDatabase.instance.insertOrUpdateRule(ruleMino);
      await AppDatabase.instance.setActiveRuleId('rule_mino');

      final all = await AppDatabase.instance.getAllRules();
      expect(all.map((r) => r.title), contains('MINO'));
      expect(AppDatabase.loadedRuleTitlesSnapshot, contains('MINO'));
      expect(AppDatabase.loadedRuleTitlesSnapshot, isNot(contains('模板·Q')));

      final epochBeforeImport = AppDatabase.ruleCacheEpoch;
      await AppDatabase.instance.importSnapshot({
        'storage': [
          {'storage_key': '__system_active_rule_id__', 'storage_value': 'rule_music'},
        ],
      });

      expect(await AppDatabase.instance.getActiveRuleId(), 'rule_mino');
      expect(AppDatabase.loadedRuleTitlesSnapshot, isNull);
      expect(AppDatabase.ruleCacheEpoch, greaterThan(epochBeforeImport));
    });
  });

  group('IsolateHostRpcHandler 缺失规则去重负缓存与快速短路', () {
    test('并发请求未安装规则仅触发负缓存收敛，新导入规则后通过 ruleCacheEpoch 立即失效并命中', () async {
      final db = await openIsolatedDb();
      final replyDir = await Directory.systemTemp.createTemp('deepcloud-rpc-test-');
      addTearDown(() async {
        await closeIsolatedDb(db);
        if (replyDir.existsSync()) await replyDir.delete(recursive: true);
      });

      final hostRule = HikerRule(id: 'my_music', title: 'MY音乐', url: 'hiker://empty');

      Future<void> dispatchLookup(int id, String title) {
        return IsolateHostRpcHandler.handle(
          request: (id, 'rule', title),
          rule: hostRule,
          webViewFetcher: null,
          cancelled: Completer<void>().future,
          getRepliesDir: () => replyDir,
          isDisposed: () => false,
          onWebViewRequest: () {},
          onWebViewFailure: () {},
          trackWrite: (_) {},
        );
      }

      // 8 路并发查询不存在的 '模板·Q'，应迅速收敛为 null
      await Future.wait([
        for (int i = 1; i <= 8; i++) dispatchLookup(i, '模板·Q'),
      ]);
      for (int i = 1; i <= 8; i++) {
        final f = File(p.join(replyDir.path, '$i.json'));
        expect(f.existsSync(), isTrue);
        expect(f.readAsStringSync().trim(), 'null');
      }

      // 命中 5s 负向缓存快速返回 null
      await dispatchLookup(9, '模板·Q');
      expect(File(p.join(replyDir.path, '9.json')).readAsStringSync().trim(), 'null');

      // 新安装 '模板·Q' 后，ruleCacheEpoch 递进且正缓存优先，立即返回新规则
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(
          id: 'rule_moban_q',
          title: '模板·Q',
          url: 'hiker://empty',
          pages: jsonEncode([
            {'path': 'hs', 'name': 'hs', 'rule': 'var demo = 1;'},
          ]),
        ),
      );
      await dispatchLookup(10, '模板·Q');
      final decoded = jsonDecode(File(p.join(replyDir.path, '10.json')).readAsStringSync());
      expect(decoded, isA<Map<String, dynamic>>());
      expect((decoded as Map)['title'], '模板·Q');
    });

    test('已加载规则集合缺少模板·Q 时，HikerIsolateRunner 执行 request(hiker://page/hs) 零超时快速收敛', () async {
      final db = await openIsolatedDb();
      addTearDown(() => closeIsolatedDb(db));

      final ruleWithoutHs = HikerRule(
        id: 'rule_music_only',
        title: 'MY音乐',
        url: 'hiker://empty',
        findRule: '''
          js:
          var hs = request('hiker://page/hs');
          var obj = JSON.parse(hs || '{}');
          setResult([{ title: (obj && obj.rule) ? 'unexpected' : 'missing_page_fast' }]);
        ''',
      );
      await AppDatabase.instance.insertOrUpdateRule(ruleWithoutHs);
      await AppDatabase.instance.getAllRules();

      final sw = Stopwatch()..start();
      final items = await HikerIsolateRunner.execute(
        rule: ruleWithoutHs,
        currentUrl: 'hiker://empty',
      );
      sw.stop();

      expect(items, hasLength(1));
      expect(items.first.title, 'missing_page_fast');
      expect(sw.elapsedMilliseconds, lessThan(4000));
    });

    test('worker.dispose 写入 __cancelled__ 标记使阻塞中的 askHost 协作式快速退出', () async {
      final db = await openIsolatedDb();
      addTearDown(() => closeIsolatedDb(db));

      final webViewEntered = Completer<void>();
      final webViewResponse = Completer<String>();
      final worker = HikerIsolateRunner(
        rule: HikerRule(id: 'cancel_rule', title: 'CancelRule', url: 'hiker://empty'),
        webViewFetcher: (_, __) {
          if (!webViewEntered.isCompleted) webViewEntered.complete();
          return webViewResponse.future;
        },
      );
      addTearDown(worker.dispose);

      await worker.initSandbox(currentUrl: 'hiker://empty', prefetchUrl: false);
      final sw = Stopwatch()..start();
      final execFuture = worker.executeCode(
        "js: fcbw('https://hang.invalid/test', {timeout: 15000}); setResult([{title: 'done'}]);",
      );
      await webViewEntered.future.timeout(const Duration(seconds: 5));
      worker.dispose();

      await expectLater(execFuture, throwsA(isA<StateError>()));
      sw.stop();
      webViewResponse.complete('');
      await worker.closed.timeout(const Duration(seconds: 2));
      expect(sw.elapsedMilliseconds, lessThan(4000));
    });
  });

  group('多线竞速失败透传与兜底轨道有界并发控制', () {
    test('MultiLineRacingEngine 记录失败线路 URL，PlayerTrackController 跳过已失败线路免于二次重放', () async {
      MultiLineRacingEngine.instance.debugResolveOverride = (_) async => null;

      final payload = jsonEncode({
        'names': ['线路1', '线路2', '线路3'],
        'urls': [
          'https://dead.invalid/1@lazyRule=.js:fail1()',
          'https://dead.invalid/2@lazyRule=.js:fail2()',
          'https://dead.invalid/3@lazyRule=.js:fail3()',
        ],
      });

      final winner = await MultiLineRacingEngine.instance.raceMultiLinePlayback(
        rawPlayUrl: payload,
        overallTimeoutMs: 1200,
      );
      expect(winner.isDirectlyPlayable, isFalse);
      expect(winner.failedUrls, hasLength(3));

      int fallbackInvocations = 0;
      final res = await PlayerTrackController.resolveFallbackTracksFastFirst(
        initialTracks: winner.candidateTracks,
        request: Completer<void>(),
        isCurrentEpisode: (r) => !r.isCompleted,
        failedTrackUrls: Set<String>.from(winner.failedUrls),
        resolveTrack: (_, __) async {
          fallbackInvocations++;
          return const [];
        },
      );

      expect(res, isNull);
      expect(fallbackInvocations, 0);
    });

    test('PlayerTrackController.resolveFallbackTracksFastFirst 限制最大并发数不超过 4 并正确完成', () async {
      var active = 0;
      var maxActive = 0;
      final tracks = List<M3u8Track>.generate(
        7,
        (i) => M3u8Track(
          label: 'Line${i + 1}',
          url: 'https://demo.invalid/$i@lazyRule=.js:$i',
          bandwidth: 0,
        ),
      );

      final res = await PlayerTrackController.resolveFallbackTracksFastFirst(
        initialTracks: tracks,
        request: Completer<void>(),
        isCurrentEpisode: (r) => !r.isCompleted,
        failedTrackUrls: <String>{},
        overallTimeout: const Duration(seconds: 3),
        resolveTrack: (_, __) async => const [],
        resolveTrackWithCancel: (track, _, __) async {
          active++;
          if (active > maxActive) maxActive = active;
          await Future<void>.delayed(const Duration(milliseconds: 25));
          active--;
          if (track.label == 'Line6') {
            return const [M3u8Track(label: 'Line6', url: 'https://cdn.invalid/6.m3u8', bandwidth: 0)];
          }
          return const [];
        },
      );

      expect(res, isNotNull);
      expect(res!.chosen.url, 'https://cdn.invalid/6.m3u8');
      expect(maxActive, lessThanOrEqualTo(4));
    });
  });

  group('首页视口栈帧规则亲和性契约', () {
    test('详情栈帧构造播放载荷与内联请求时严格使用 topFrame.rule 而非外部切换后的全局规则', () async {
      AppSettings.debugVarWriterOverride = (_, __) async {};
      await AppSettings.instance.setRuleAggregationOverride('MINO', true);
      addTearDown(() async {
        await AppSettings.instance.setRuleAggregationOverride('MINO', null);
        AppSettings.debugVarWriterOverride = null;
      });

      final minoRule = HikerRule(id: 'mino_id', title: 'MINO', url: 'hiker://empty');
      final musicRule = HikerRule(id: 'music_id', title: 'MY音乐', url: 'hiker://empty');
      final ep1 = RuleItem(
        title: '第01集',
        colType: ArticleColType.flexButton,
        url: 'https://mino.invalid/play/1@lazyRule=.js:eval(JSON.parse(request("hiker://page/hs")).rule)',
      );
      final ep2 = RuleItem(
        title: '第02集',
        colType: ArticleColType.flexButton,
        url: 'https://mino.invalid/play/2@lazyRule=.js:eval(JSON.parse(request("hiker://page/hs")).rule)',
      );
      final detailFrame = PageFrame(
        sessionId: 'detail_mino_1',
        rule: minoRule,
        entry: 'detail',
        targetUrl: 'https://mino.invalid/detail/1',
        pageTitle: '测试剧集',
        items: [ep1, ep2],
      );

      final inlineReq = HomeDetailAggregationHelper.buildInlineRequestIfAllowed(
        rule: detailFrame.rule,
        topFrame: detailFrame,
        item: ep1,
        url: ep1.url!,
        title: ep1.title,
        isTv: false,
        stackDepth: 2,
      );
      expect(inlineReq, isNotNull);
      expect(inlineReq!.ruleTitle, 'MINO');
      expect(inlineReq.ruleTitle, isNot(musicRule.title));

      final payload = HomeDetailAggregationHelper.resolvePlayPayloadAndPlaylist(
        topFrame: detailFrame,
        item: ep1,
        fallbackUrl: ep1.url!,
        ruleTitle: detailFrame.rule.title,
      );
      expect(payload.episodes, hasLength(2));
      expect(
        HomeDetailAggregationHelper.formatTitle(detailFrame, ep1.title, detailFrame.rule.title),
        contains('测试剧集'),
      );
    });
  });
}
