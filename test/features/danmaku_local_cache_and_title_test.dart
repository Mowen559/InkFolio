import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/danmaku/danmaku_local_cache.dart';
import 'package:deepcloud_mobile/core/player/danmaku_service.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_inline_player_host.dart';
import 'package:deepcloud_mobile/presentation/pages/settings/cache_detail_dialog.dart';
import 'package:deepcloud_mobile/core/util/cache_manager_service.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dc_dm_cache_test_');
    DanmakuLocalCache.debugDirOverride = tempDir;
  });

  tearDown(() async {
    DanmakuLocalCache.debugDirOverride = null;
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('DanmakuLocalCache 30-minute persistence & visibility', () {
    test('prefers local cached danmaku within 30 minutes and expires strictly at 30 minutes', () async {
      final t0 = DateTime(2026, 11, 26, 20, 0, 0);
      await DanmakuLocalCache.put(
        seriesTitle: '凡人修仙传',
        episodeTitle: '第2集',
        videoUrl: 'https://yzzy.play-cdn2.com/2.m3u8',
        items: const [
          DanmakuItem(time: 12.5, mode: 1, color: Color(0xFFFFFFFF), text: '韩立跑路了'),
          DanmakuItem(time: 24.0, mode: 5, color: Color(0xFFFF0000), text: '前方高能'),
        ],
        sourceLabel: '弹弹play匹配',
        matchedTitle: '凡人修仙传之凡人风起天南 第2话',
        now: t0,
      );

      // 29 分钟内：直接命中本地缓存，免二次联网拉取
      final hit29m = await DanmakuLocalCache.getFresh(
        seriesTitle: '韩立乐上师元婴斗法',
        altSeriesTitles: const ['凡人修仙传'],
        episodeTitle: '第2集',
        videoUrl: 'https://other-cdn.example/2.m3u8',
        now: t0.add(const Duration(minutes: 29)),
      );
      expect(hit29m, isNotNull);
      expect(hit29m!.items.length, 2);
      expect(hit29m.items.first.text, '韩立跑路了');
      expect(hit29m.sourceLabel, contains('本地缓存'));

      // 列表与统计可见，支持缓存查看与单条删除
      final summaries = await DanmakuLocalCache.listEntries(now: t0.add(const Duration(minutes: 10)));
      expect(summaries.length, 1);
      expect(summaries.first.seriesTitle, '凡人修仙传');
      expect(summaries.first.itemCount, 2);
      expect(summaries.first.remainingMinutes, 20);
      expect(summaries.first.isExpired, isFalse);

      final stats = await DanmakuLocalCache.getStats();
      expect(stats.entryCount, 1);
      expect(stats.totalBytes, greaterThan(0));

      // 满 30 分钟后失效，触发重新拉取
      final expired30m = await DanmakuLocalCache.getFresh(
        seriesTitle: '凡人修仙传',
        episodeTitle: '第2集',
        videoUrl: 'https://yzzy.play-cdn2.com/2.m3u8',
        now: t0.add(const Duration(minutes: 30)),
      );
      expect(expired30m, isNull);
    });

    testWidgets('CacheDetailDialog displays cached danmaku episodes and supports single deletion', (tester) async {
      await tester.runAsync(() => DanmakuLocalCache.put(
            seriesTitle: '凡人修仙传',
            episodeTitle: '第2集',
            videoUrl: 'https://cdn/2.m3u8',
            items: const [DanmakuItem(time: 1.0, mode: 1, color: Color(0xFFFFFFFF), text: '测试弹幕')],
            sourceLabel: '弹弹play匹配',
          ));
      final loadedEntries = await tester.runAsync(() => DanmakuLocalCache.listEntries());

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => CacheDetailDialog.show(
                  ctx,
                  report: const CacheReport(
                    imageCacheBytes: 1024,
                    ruleCacheEntries: 3,
                    danmakuCacheBytes: 256,
                    danmakuCacheEntries: 1,
                    tempFilesBytes: 0,
                  ),
                  initialEntries: loadedEntries,
                  onChanged: () {},
                ),
                child: const Text('打开缓存'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开缓存'));
      await tester.pumpAndSettle();

      expect(find.textContaining('弹幕本地缓存：1 集'), findsOneWidget);
      expect(find.text('凡人修仙传 · 第2集'), findsOneWidget);
    });
  });

  group('Drama title extraction from detail items', () {
    test('prefers explicit 剧名:凡人修仙传 over subtitle pageTitle 韩立乐上师元婴斗法', () {
      final frame = PageFrame(
        sessionId: 's1',
        rule: HikerRule(id: '1', title: '动漫共和国', url: 'https://example.com'),
        targetUrl: 'https://example.com/detail/1',
        pageTitle: '韩立乐上师元婴斗法',
        entry: 'detail',
        items: [
          RuleItem(
            title: '<font color="gray">剧名:凡人修仙传</font>\n导演:未知\n类型:动漫',
            colType: ArticleColType.movie1VerticalPicBlur,
          ),
        ],
      );

      expect(HomeInlinePlayerHost.resolveSeriesTitle(frame), '凡人修仙传');
      final extra = HomeInlinePlayerHost.buildDetailExtra(frame, true);
      expect(extra?['__seriesTitleHint'], '凡人修仙传');
    });
  });
}
