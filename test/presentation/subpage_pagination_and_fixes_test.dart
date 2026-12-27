import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/audio_queue_cluster.dart';
import 'package:deepcloud_mobile/core/player/models/music_track.dart';
import 'package:deepcloud_mobile/core/router/action/action_media_nav_executor.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/router/hiker_page_flags.dart';
import 'package:deepcloud_mobile/core/util/hiker_url_resolver.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/subpage_page.dart';

void main() {
  group('HikerPageFlags 分页修饰符解析', () {
    test('识别 #page=fypage#、#autoPage# 与独立 fypage 占位，并正确剥离', () {
      final f1 = HikerPageFlags.parse('hiker://empty#page=fypage#noHistory#');
      expect(f1.hasFypage, isTrue);
      expect(f1.noHistory, isTrue);
      expect(f1.supportsPagination, isTrue);
      expect(HikerPageFlags.stripFlags('hiker://empty#page=fypage#noHistory#'), 'hiker://empty');

      final f2 = HikerPageFlags.parse('https://example.com/list?page=fypage');
      expect(f2.hasFypage, isTrue);
      expect(f2.supportsPagination, isTrue);

      final f3 = HikerPageFlags.parse('hiker://empty#autoPage#');
      expect(f3.autoPage, isTrue);
      expect(f3.supportsPagination, isTrue);

      final f4 = HikerPageFlags.parse('hiker://empty#noHistory#');
      expect(f4.supportsPagination, isFalse);
    });

    test('fypage 后跟 @rule= 也判定为可分页，且占位符按真实页码替换', () {
      final f5 = HikerPageFlags.parse(
          'hiker://empty?page=fypage@rule=js:getParam("page")');
      expect(f5.hasFypage, isTrue);
      expect(f5.supportsPagination, isTrue);

      expect(
        HikerUrlResolver.replaceFypagePlaceholder(
            'hiker://empty?page=fypage@rule=js:x', 3),
        'hiker://empty?page=3@rule=js:x',
      );
      expect(
        HikerUrlResolver.replaceFypagePlaceholder(
            'https://a.example/list?p=fypage#', 2),
        'https://a.example/list?p=2#',
      );
      expect(
        HikerUrlResolver.replaceFypagePlaceholder(
            'https://a.example/x?page=fypage&size=10', 4),
        'https://a.example/x?page=4&size=10',
      );
      // 不含 fypage 占位符的 URL 原样返回
      expect(
        HikerUrlResolver.replaceFypagePlaceholder(
            'https://a.example/x?page=5', 6),
        'https://a.example/x?page=5',
      );
    });
  });

  group('空白 toast:// 防弹出空白黑条 SnackBar', () {
    testWidgets('toast:// 空消息与纯空白消息不弹出 SnackBar，非空消息正常弹出', (tester) async {
      final rule = HikerRule(id: 'r1', title: '测试规则', url: 'hiker://empty');
      final item = RuleItem(title: '章完提示', url: 'toast://');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  TextButton(
                    onPressed: () => ActionMediaNavExecutor.tryExecute(
                      context: context,
                      nav: HikerNavigation(kind: HikerNavKind.toast, url: ''),
                      item: item,
                      rule: rule,
                      onPlayVideo: (_, __) {},
                    ),
                    child: const Text('empty'),
                  ),
                  TextButton(
                    onPressed: () => ActionMediaNavExecutor.tryExecute(
                      context: context,
                      nav: HikerNavigation(kind: HikerNavKind.toast, url: '   '),
                      item: item,
                      rule: rule,
                      onPlayVideo: (_, __) {},
                    ),
                    child: const Text('spaces'),
                  ),
                  TextButton(
                    onPressed: () => ActionMediaNavExecutor.tryExecute(
                      context: context,
                      nav: HikerNavigation(kind: HikerNavKind.toast, url: '已是最后一章'),
                      item: item,
                      rule: rule,
                      onPlayVideo: (_, __) {},
                    ),
                    child: const Text('nonempty'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('empty'));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);

      await tester.tap(find.text('spaces'));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);

      await tester.tap(find.text('nonempty'));
      await tester.pump();
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('已是最后一章'), findsOneWidget);
    });
  });

  group('AudioQueueCluster 听书 bookId 防退化为 hiker://empty', () {
    test('detailUrl/bookId 为 hiker://empty 时按规则+书名隔离，避免跨书互覆进度', () {
      final rule = HikerRule(id: 'ab1', title: '春书阁', type: 'audio', url: 'hiker://empty');
      const trackA = AudioTrack(
        id: 't1',
        title: '第1集',
        artist: '播音员',
        album: '剑来',
        url: 'https://audio.example/1.mp3',
        isAudiobook: true,
        bookId: 'hiker://empty',
        detailUrl: 'hiker://empty',
      );
      const trackB = AudioTrack(
        id: 't2',
        title: '第1集',
        artist: '播音员',
        album: '遮天',
        url: 'https://audio.example/2.mp3',
        isAudiobook: true,
        detailUrl: 'hiker://empty',
      );
      const trackEmpty = AudioTrack(
        id: 't3',
        title: '第1集',
        artist: '',
        album: '',
        url: 'https://audio.example/3.mp3',
        isAudiobook: true,
        detailUrl: 'hiker://empty',
      );

      final resA = AudioQueueCluster.buildPlaylist(
        frameItems: null,
        anchorItem: null,
        activeTrack: trackA,
        rule: rule,
        detailUrl: 'hiker://empty',
      );
      final resB = AudioQueueCluster.buildPlaylist(
        frameItems: null,
        anchorItem: null,
        activeTrack: trackB,
        rule: rule,
        detailUrl: 'hiker://empty',
      );
      final resEmpty = AudioQueueCluster.buildPlaylist(
        frameItems: null,
        anchorItem: null,
        activeTrack: trackEmpty,
        rule: null,
        detailUrl: 'hiker://empty',
      );

      expect(resA.current.bookId, 'ab:春书阁::剑来');
      expect(resB.current.bookId, 'ab:春书阁::遮天');
      expect(resA.current.bookId, isNot(equals(resB.current.bookId)));
      expect(resEmpty.current.bookId, isNull);
    });
  });

  group('SubpagePage 分页构建契约', () {
    testWidgets('带 #page=fypage# 的子页面支持长列表滚动渲染且零异常', (tester) async {
      final rule = HikerRule(id: 'n1', title: '书旗小说', url: 'hiker://empty');
      final items = List<RuleItem>.generate(
        60,
        (i) => RuleItem(title: '第 ${i + 1} 段正文内容', url: 'toast://'),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: SubpagePage(
            rule: rule,
            subpagePath: 'read',
            initialTitle: '开始阅读（第 1 章）',
            targetUrl: 'hiker://empty#page=fypage#noHistory#',
            initialItemsForTesting: items,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('第 1 段正文内容'), findsOneWidget);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -1800));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
