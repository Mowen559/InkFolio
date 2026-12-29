import 'package:deepcloud_mobile/core/config/danmaku_preferences.dart';
import 'package:deepcloud_mobile/core/kernel/hiker_adapter.dart';
import 'package:deepcloud_mobile/core/player/danmaku/dynamic_danmaku_plugin_coordinator.dart';
import 'package:deepcloud_mobile/core/player/danmaku_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/danmaku_renderer_helper.dart';
import 'package:deepcloud_mobile/presentation/components/danmaku_view.dart';
import 'package:deepcloud_mobile/presentation/pages/player/danmaku_match_sheet.dart';
import 'package:deepcloud_mobile/presentation/pages/player/danmaku_match_sheet_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('DanmakuView avoids full-screen Opacity saveLayer widget', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            height: 220,
            child: DanmakuView(
              enabled: true,
              opacity: 0.75,
              currentPosition: Duration(seconds: 10),
              danmakuList: [
                DanmakuItem(time: 10.0, text: '测试弹幕', mode: 1, color: Colors.white),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(RepaintBoundary), findsWidgets);
  });

  test('DanmakuTrackScheduler estimates widths fast and mid-video watermark suppresses old scroll items', () {
    final items = List.generate(
      3000,
      (i) => DanmakuItem(time: i * 0.2, text: '弹幕内容_$i', mode: 1, color: Colors.white),
    );
    final scheduler = DanmakuTrackScheduler();
    final cache = DanmakuPainterCache();
    final sw = Stopwatch()..start();
    final assigned = scheduler.resolveAssignments(
      sortedItems: items,
      screenWidth: 1280,
      windowSec: 8.5,
      trackCount: 10,
      fontSize: 15,
      colorMode: DanmakuColorMode.soft,
      painterCache: cache,
    );
    sw.stop();
    expect(assigned, hasLength(3000));
    expect(sw.elapsedMilliseconds, lessThan(200));

    final active = DanmakuView.selectActiveIndices(
      const [
        DanmakuItem(time: 7.0, text: '旧滚动', mode: 1, color: Colors.white),
        DanmakuItem(time: 10.2, text: '新滚动', mode: 1, color: Colors.white),
      ],
      10.5,
      windowSec: 8.5,
      minEntryTimeSec: 10.0,
    );
    expect(active, [1]);
  });

  testWidgets('DanmakuMatchSheet renders cleanly in tight phone landscape height without Flexible crash', (tester) async {
    tester.view.physicalSize = const Size(760, 320);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => DanmakuMatchSheet.show(
                context: ctx,
                seriesTitle: '测试剧集名很长很长',
                episodeTitle: '第01集',
                videoUrl: 'https://example.com/1.m3u8',
                currentSourceLabel: '超长弹幕源名称测试',
                currentCount: 1234,
                onDanmakuLoaded: (_) {},
              ),
              child: const Text('OPEN_DM'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OPEN_DM'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('搜索'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DanmakuCandidateList(
                  scrollableInside: false,
                  hasPlugins: true,
                  expandedParent: null,
                  onBackFromExpanded: () {},
                  onTapCandidate: (_) {},
                  candidates: const [
                    DanmakuPluginSearchCandidate(
                      providerId: 'p1',
                      sourceLabel: '测试源',
                      title: '候选一',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('候选一'), findsOneWidget);
  });

  test('HikerAdapter.isDanmakuProviderRule does not misclassify DeepApp or doc/tool rules', () {
    final deepApp = HikerRule(
      id: 'my_app',
      title: '某影视聚合 App',
      url: 'deepapp://my_app',
      sourceJson: '{"kind":"DeepApp","app":{"id":"my_app"}}',
      findRule: '// supports danmaku-provider',
    );
    expect(HikerAdapter.isDanmakuProviderRule(deepApp), isFalse);

    final toolRule = HikerRule(
      id: 'doc_rule',
      title: '弹幕开发说明文档',
      url: 'hiker://empty',
      findRule: 'js: // danmu#',
    );
    expect(HikerAdapter.isDanmakuProviderRule(toolRule), isFalse);

    final realDm = HikerRule(
      id: 'dmbox',
      title: 'dm盒子',
      url: 'hiker://empty',
      pages: '[{"path":"danmu#test"}]',
    );
    expect(HikerAdapter.isDanmakuProviderRule(realDm), isTrue);
  });

  test('DanmakuItem.dedupeBurstSpam limits identical text inside short window while preserving order', () {
    final items = <DanmakuItem>[
      for (var i = 0; i < 6; i++) DanmakuItem(time: 1.0 + i * 0.3, mode: 1, color: Colors.white, text: '哈哈哈'),
      const DanmakuItem(time: 1.5, mode: 1, color: Colors.white, text: '前方高能'),
      const DanmakuItem(time: 6.0, mode: 1, color: Colors.white, text: '哈哈哈'),
    ];
    final deduped = DanmakuItem.dedupeBurstSpam(items, windowSec: 3.0, maxSameText: 2);
    expect(deduped.where((e) => e.text == '哈哈哈').length, 3);
    expect(deduped.where((e) => e.text == '前方高能').length, 1);
    expect(deduped.last.time, 6.0);
  });

  test('DanmakuItem.parseXmlDanmakuAsync matches sync parser for both small and large payloads', () async {
    final smallXml = '<i><d p="1.5,1,25,16777215">你好</d><d p="3.2,5,25,16711680">顶部</d></i>';
    final asyncSmall = await DanmakuItem.parseXmlDanmakuAsync(smallXml);
    expect(asyncSmall.length, 2);
    expect(asyncSmall.first.text, '你好');

    final buf = StringBuffer('<i>');
    for (var i = 0; i < 1200; i++) {
      buf.write('<d p="${i * 0.1},1,25,16777215">弹幕内容$i</d>');
    }
    buf.write('</i>');
    final largeXml = buf.toString();
    expect(largeXml.length, greaterThan(32768));
    final syncLarge = DanmakuItem.parseXmlDanmaku(largeXml);
    final asyncLarge = await DanmakuItem.parseXmlDanmakuAsync(largeXml);
    expect(asyncLarge.length, syncLarge.length);
    expect(asyncLarge.last.text, syncLarge.last.text);
  });

  testWidgets('DanmakuPainterCache prewarms lookahead window and disposes cleanly', (tester) async {
    final cache = DanmakuPainterCache();
    final items = <DanmakuItem>[
      const DanmakuItem(time: 1.0, mode: 1, color: Colors.white, text: '预热1'),
      const DanmakuItem(time: 1.8, mode: 1, color: Colors.cyan, text: '预热2'),
      const DanmakuItem(time: 5.0, mode: 1, color: Colors.yellow, text: '远期不预热'),
    ];
    cache.prewarmWindow(
      sortedItems: items,
      curSec: 0.8,
      nowMs: 1000,
      fontSize: 15,
      colorMode: DanmakuColorMode.soft,
      opacity: 0.85,
      dpr: 2.0,
    );
    expect(cache.length, 2);
    // 300ms 内重复调用节流生效
    cache.prewarmWindow(
      sortedItems: items,
      curSec: 4.5,
      nowMs: 1100,
      fontSize: 15,
      colorMode: DanmakuColorMode.soft,
      opacity: 0.85,
      dpr: 2.0,
    );
    expect(cache.length, 2);
    await tester.pump();
    cache.clear();
    expect(cache.length, 0);
  });
}
