import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/browser/hiker_ad_blocker.dart';
import 'package:deepcloud_mobile/core/engine/hiker_debug_console.dart';
import 'package:deepcloud_mobile/core/engine/hiker_x5_event_bus.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_service.dart';
import 'package:deepcloud_mobile/core/player/m3u8_cleaner_service.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/router/hiker_page_flags.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_item_context_menu.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔视界原生全量补齐能力矩阵测试', () {
    test('1. HikerPageFlags 解析全部海阔主题与行为修饰符并剥离纯净 URL', () {
      const url = 'https://example.com/p#fullTheme##gameTheme##noRefresh##autoPage##noHistory#';
      final flags = HikerPageFlags.parse(url);
      expect(flags.fullTheme, isTrue);
      expect(flags.gameTheme, isTrue);
      expect(flags.hideAppBar, isTrue);
      expect(flags.preferLandscape, isTrue);
      expect(flags.noRefresh, isTrue);
      expect(flags.autoPage, isTrue);
      expect(flags.noHistory, isTrue);
      expect(HikerPageFlags.stripFlags(url), 'https://example.com/p');
    });

    test('2. M3u8CleanerService 修复相对路径、绝对化 Key 并剔除 DISCONTINUITY 广告块', () {
      const sample = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-KEY:METHOD=AES-128,URI="enc.key"
#EXTINF:6.0,
seg001.ts
#EXT-X-DISCONTINUITY
#EXTINF:5.0,
ad_clip_1.ts
#EXTINF:5.0,
ad_clip_2.ts
#EXT-X-DISCONTINUITY
#EXTINF:6.0,
/cdn/seg002.ts
#EXT-X-ENDLIST
''';
      final fixed = M3u8CleanerService.instance.fixM3u8(
        'https://media.example.com/hls/v1/index.m3u8',
        sample,
      );
      expect(fixed, contains('URI="https://media.example.com/hls/v1/enc.key"'));
      expect(fixed, contains('https://media.example.com/hls/v1/seg001.ts'));
      expect(fixed, contains('https://media.example.com/cdn/seg002.ts'));
      expect(fixed, isNot(contains('ad_clip_1.ts')));
      expect(fixed, isNot(contains('ad_clip_2.ts')));
    });

    test('3. M3u8CleanerService 配合 LocalMediaProxyService 提供本地 /cached-m3u8/ 端点', () async {
      await LocalMediaProxyService.instance.start(preferredPort: 0);
      addTearDown(() async => LocalMediaProxyService.instance.stop());

      final localUrl = M3u8CleanerService.instance.registerPlaylist(
        'https://media.example.com/live.m3u8',
        '#EXTM3U\n#EXTINF:4.0,\nhttps://media.example.com/1.ts\n#EXT-X-ENDLIST',
      );
      expect(localUrl, startsWith('http://127.0.0.1:'));
      expect(localUrl, contains('/cached-m3u8/'));
    });

    test('4. HikerAdBlocker 零内置规则且支持域名、ABP 简写与正则拦截', () async {
      final blocker = HikerAdBlocker.instance;
      await blocker.setRules(const [], persist: false);
      expect(blocker.shouldBlock('https://ads.example.com/banner.js'), isFalse);

      await blocker.setRules(
        const ['||ads.example.com^', '/tracker\\.gif/i', 'bad.domain.test'],
        persist: false,
      );
      expect(blocker.shouldBlock('https://sub.ads.example.com/a.js'), isTrue);
      expect(blocker.shouldBlock('https://ok.example.com/tracker.gif?x=1'), isTrue);
      expect(blocker.shouldBlock('https://bad.domain.test/v.mp4'), isTrue);
      expect(blocker.shouldBlock('https://clean.example.com/video.m3u8'), isFalse);
      await blocker.setRules(const [], persist: false);
    });

    test('5. HikerJsEngine 补齐 API: fixM3u8/getColTypes/refreshX5/addListener/log', () async {
      HikerDebugConsole.instance.clear();
      final x5Events = <HikerX5Event>[];
      final sub = HikerX5EventBus.instance.stream.listen(x5Events.add);
      addTearDown(() async => sub.cancel());

      final rule = HikerRule(
        id: 'parity_test',
        title: '原生补全测试规则',
        url: 'hiker://empty',
      );
      final engine = HikerJsEngine(
        rule: rule,
        persistVariable: (_, __) async {},
        rulesMetaHandler: (op, count) => op == 'count' ? '12' : '[{"title":"A"}]',
      );
      addTearDown(engine.dispose);

      await engine.initSandbox(
        currentUrl: 'hiker://empty',
        initialVariables: const {},
      );

      final items = await engine.executeCode('''
        js:
        log('parity_probe_log');
        var fixed = fixM3u8('https://cdn.test/a/index.m3u8', '#EXTM3U\\n#EXTINF:5,\\n1.ts');
        var types = JSON.parse(getColTypes());
        var cnt = getRuleCount();
        refreshX5WebView('https://x5.test/view');
        refreshX5Desc('float&&240');
        addListener('onClose', function() {
          putMyVar('closed_flag', 'yes');
        });
        setResult([{
          title: fixed + '|' + types.length + '|' + cnt,
          url: 'hiker://empty',
          col_type: 'text_1'
        }]);
      ''');

      expect(items, hasLength(1));
      expect(items.first.title, contains('https://cdn.test/a/1.ts'));
      expect(items.first.title, contains('|${ArticleColType.values.length}|12'));

      // 验证调试日志已进入环形控制台
      expect(HikerDebugConsole.instance.exportText(ruleTitle: rule.title), contains('parity_probe_log'));

      // 验证 X5 事件总线收到 URL 与高度刷新
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(x5Events.any((e) => e.kind == HikerX5EventKind.refreshUrl && e.payload == 'https://x5.test/view'), isTrue);
      expect(x5Events.any((e) => e.kind == HikerX5EventKind.refreshDesc && e.payload == 'float&&240'), isTrue);

      // 验证生命周期事件 onClose 正确执行回调
      engine.dispatchLifecycleEvent('onClose');
      final check = await engine.executeCode('''
        js:
        setResult([{ title: getMyVar('closed_flag', 'no'), url: 'hiker://empty' }]);
      ''');
      expect(check.first.title, 'yes');
    });

    test('6. HikerItemContextMenu 解析 extra.longClick 自定义长按菜单项', () {
      final item = RuleItem(
        title: '测试影片',
        url: 'https://example.com/v/1',
        extra: {
          'longClick': [
            {'title': '置顶收藏', 'js': "putMyVar('pin','1');refreshPage();"},
            {'title': '编辑配置', 'js': 'editFile://hiker://files/cfg.json'},
          ],
        },
      );
      final actions = HikerItemContextMenu.parseLongClickActions(item);
      expect(actions, hasLength(2));
      expect(actions[0].title, '置顶收藏');
      expect(actions[1].js, 'editFile://hiker://files/cfg.json');
    });

    test('7. HikerActionParser 准确识别 download/editFile/openFile/collection/filter/magnet 协议', () {
      expect(HikerActionParser.parseNavigation('download://https://a.com/1.mp4').kind, HikerNavKind.download);
      expect(HikerActionParser.parseNavigation('editFile://hiker://files/a.json').kind, HikerNavKind.editFile);
      expect(HikerActionParser.parseNavigation('openFile://hiker://files/a.txt').kind, HikerNavKind.openFile);
      expect(HikerActionParser.parseNavigation('hiker://collection').kind, HikerNavKind.collection);
      expect(HikerActionParser.parseNavigation('hiker://filter?type=area&value=大陆').kind, HikerNavKind.filter);
      expect(HikerActionParser.parseNavigation('magnet:?xt=urn:btih:1234567890').kind, HikerNavKind.magnet);
    });

    testWidgets('8. HikerItemContextMenu 弹窗优先展示 extra.longClick 并触发执行回调', (tester) async {
      RuleItem? executed;
      final item = RuleItem(
        title: '卡片A',
        url: 'https://example.com/a',
        extra: {
          'longClick': [
            {'title': '删除记录', 'js': "toast://deleted"},
          ],
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => HikerItemContextMenu.show(
                  context: context,
                  item: item,
                  rule: HikerRule(id: 'r1', title: '测试规则', url: 'hiker://empty'),
                  onExecuteAction: (synthetic) => executed = synthetic,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('删除记录'), findsOneWidget);
      expect(find.text('查看规则调试日志'), findsOneWidget);

      await tester.tap(find.text('删除记录'));
      await tester.pumpAndSettle();
      expect(executed?.url, 'toast://deleted');
    });
  });
}
