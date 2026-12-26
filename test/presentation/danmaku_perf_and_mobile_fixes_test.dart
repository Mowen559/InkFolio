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
}
