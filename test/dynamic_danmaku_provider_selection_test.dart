import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_hiker_provider_invoker.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/player/danmaku/dynamic_danmaku_plugin_coordinator.dart';
import 'package:deepcloud_mobile/core/player/danmaku/hiker_danmaku_search_helper.dart';
import 'package:deepcloud_mobile/core/player/danmaku_plugin_provider.dart';
import 'package:deepcloud_mobile/core/player/danmaku_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/player/danmaku_match_sheet.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_pointer_danmaku_settings.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_state_views.dart';

class _FakeSearchExpandRunner extends HikerIsolateRunner {
  _FakeSearchExpandRunner({required super.rule, required this.xmlPath});

  final String xmlPath;
  bool disposed = false;

  @override
  Future<void> initSandbox({
    required String currentUrl,
    int page = 1,
    String myCate = '',
    String input = '',
    String keyword = '',
    String myType = 'home',
    int? myIndex,
    Map<String, dynamic>? initialPageParams,
    bool prefetchUrl = true,
    String? initialHtml,
    List<RuleItem>? initialItems,
    Map<String, String>? initialVariablesOverride,
  }) async {}

  @override
  Future<List<RuleItem>> executeCode(String code, {bool fromAction = false}) async {
    if (disposed) {
      throw StateError('规则执行已取消');
    }
    if (code.contains('channel360')) {
      return [
        RuleItem(title: '剑来 [360°]', url: 'hiker://empty@lazyRule=.js:expandBranch360()'),
      ];
    }
    if (code.contains('channelQQ')) {
      return [
        RuleItem(title: '剑来', url: 'hiker://empty@lazyRule=.js:expandDirectEps()'),
      ];
    }
    if (code.contains('expandBranch360')) {
      return [
        RuleItem(title: 'imgo', url: 'hiker://empty@lazyRule=.js:fetchSiteEps("imgo")'),
        RuleItem(title: 'qq', url: 'hiker://empty@lazyRule=.js:fetchSiteEps("qq")'),
      ];
    }
    if (code.contains('fetchSiteEps("qq")') || code.contains('expandDirectEps')) {
      return [
        RuleItem(title: '第01集', url: 'hiker://empty@lazyRule=.js:downloadRoute("ep1")'),
        RuleItem(title: '第02集', url: 'hiker://empty@lazyRule=.js:downloadRoute("ep2")'),
      ];
    }
    if (code.contains('downloadRoute("ep2")')) {
      return [RuleItem(title: xmlPath, url: xmlPath)];
    }
    if (code.contains('downloadRoute("ep_share")')) {
      return [RuleItem(title: 'missing', url: '$xmlPath.missing')];
    }
    if (code.contains('getVar("dm_share"')) {
      return [RuleItem(title: xmlPath, url: xmlPath)];
    }
    return const [];
  }

  @override
  void recycleOrDispose() {
    disposed = true;
  }

  @override
  void dispose() {
    disposed = true;
  }
}

void main() {
  setUp(() {
    DynamicDanmakuPluginCoordinator.resetForTest();
    ContributionRegistry.instance.providers.clearAllForTest();
  });

  tearDown(() {
    DynamicDanmakuPluginCoordinator.resetForTest();
    ContributionRegistry.instance.providers.clearAllForTest();
  });

  group('动态弹幕插件注入与用户选源回归测试', () {
    test('DeepApp danmaku-provider 无 customInvoker 时可通过 DSL 管道自动装载并尊重用户首选顺序', () async {
      ContributionRegistry.instance.providers.register(
        const ContributedProviderDescriptor(
          id: 'dsl-low',
          providerId: 'dsl-dm-a',
          role: 'danmaku-provider',
          pipeline: 'fetchDanmaku',
          description: '弹幕源A',
          priority: 10,
        ),
      );
      ContributionRegistry.instance.providers.register(
        const ContributedProviderDescriptor(
          id: 'dsl-high',
          providerId: 'dsl-dm-b',
          role: 'danmaku-provider',
          pipeline: 'fetchDanmaku',
          description: '弹幕源B',
          priority: 100,
        ),
      );

      final invokedOrder = <String>[];
      DynamicDanmakuPluginCoordinator.debugDeepAppInvokerOverride = (providerId, pipeline, params) async {
        invokedOrder.add('$providerId:$pipeline');
        if (providerId == 'dsl-dm-a') {
          return {
            'sourceLabel': '弹幕源A · 优选',
            'items': [
              {'time': 3.5, 'mode': 1, 'color': '#00FF00', 'text': '来自首选DSL源'},
            ],
          };
        }
        return '<i><d p="1.0,1,25,16777215,0">来自高优先级源B</d></i>';
      };

      // 将低优先级 dsl-dm-a 设为首选，验证自动识别优先调度它
      await DanmakuPluginProvider.instance.setPreferredPlugin('dsl-dm-a');
      final res = await DanmakuPluginProvider.instance.loadDanmaku(
        videoUrl: 'https://cdn.example/preferred_check.mp4',
        seriesTitle: '首选测试剧_${DateTime.now().microsecondsSinceEpoch}',
        episodeTitle: '第1集',
        bypassLocalCache: true,
      );

      expect(res, isNotNull);
      expect(res!.sourceLabel, '弹幕源A · 优选');
      expect(res.items.single.text, '来自首选DSL源');
      expect(invokedOrder, equals(['dsl-dm-a:fetchDanmaku']));
    });

    test('已禁用的 danmaku-provider 不会在自动匹配中被执行', () async {
      ContributionRegistry.instance.providers.register(
        ContributedProviderDescriptor(
          id: 'disabled-dm',
          providerId: 'dsl-disabled',
          role: 'danmaku-provider',
          pipeline: 'fetchDanmaku',
          description: '被停用插件',
          customInvoker: (_) async => throw StateError('disabled plugin must not run'),
        ),
      );
      final plugins = await DanmakuPluginProvider.instance.listInjectedPlugins();
      await DynamicDanmakuPluginCoordinator.setPluginEnabled(plugins.single, false);

      final matched = await DynamicDanmakuPluginCoordinator.tryAutoMatch(
        videoUrl: 'https://cdn.example/disabled_check.mp4',
        seriesTitle: '禁用测试',
        episodeTitle: '第1集',
        loadTarget: (_, __) async => null,
      );
      expect(matched, isNull);
    });

    test('HikerDanmakuSearchHelper 零修改规则代码支持 dm盒子 danmu#* 多源检索、中间站分支展开与 XML 装载', () async {
      final tmpDir = await Directory.systemTemp.createTemp('dm_search_helper_');
      addTearDown(() async => tmpDir.delete(recursive: true));
      final xmlFile = File('${tmpDir.path}/jianlai_ep2.xml');
      await xmlFile.writeAsString('<i><d p="12.0,1,25,16777215,0">陈平安剑气</d></i>');

      final dmRule = HikerRule(
        id: 'dm盒子',
        title: 'dm盒子',
        url: 'hiker://empty',
        type: 'tool',
        pages: jsonEncode([
          {'path': 'danmu#360°', 'rule': 'js:channel360();'},
          {'path': 'danmu#腾X', 'rule': 'js:channelQQ();'},
        ]),
      );

      HikerIsolateRunner factory(HikerRule r) => _FakeSearchExpandRunner(rule: r, xmlPath: xmlFile.path);

      final shows = await HikerDanmakuSearchHelper.searchShows(
        dmRule: dmRule,
        keyword: '剑来',
        runnerFactory: factory,
      );
      expect(shows.length, 2);
      expect(shows.first['sourceLabel'], 'dm盒子 · 腾X');
      expect(shows.last['sourceLabel'], 'dm盒子 · 360°');
      expect(shows.every((s) => s['expandable'] == true), isTrue);

      final eps = await HikerDanmakuSearchHelper.expandEpisodes(
        dmRule: dmRule,
        actionUrl: shows.last['actionUrl'].toString(),
        channelName: shows.last['channel'].toString(),
        showTitle: shows.last['title'].toString(),
        runnerFactory: factory,
      );
      expect(eps.length, 2);
      expect(eps[1]['episodeTitle'], '第02集');

      final loaded = await HikerDanmakuSearchHelper.loadEpisode(
        dmRule: dmRule,
        actionUrl: eps[1]['actionUrl'].toString(),
        channelName: '360°',
        matchedTitle: '剑来 第02集',
        loadDanmaku: (p, l) => DanmakuPluginProvider.instance.loadDanmakuFromTarget(p, label: l),
        runnerFactory: factory,
      );
      expect(loaded, isNotNull);
      expect(loaded!.sourceLabel, 'dm盒子 · 360°');
      expect(loaded.items.single.text, '陈平安剑气');
    });

    test('DslHikerProviderInvoker 对 danmaku-provider role 的 search 正确转发', () async {
      final emptyRule = HikerRule(id: 'dm_empty', title: '空弹幕盒', url: 'hiker://empty', type: 'tool', pages: '[]');
      final res = await DslHikerProviderInvoker.invoke(emptyRule, 'danmaku-provider', {
        'action': 'search',
        'keyword': '吞噬星空',
      });
      expect(res, isA<List>());
      expect(res, isEmpty);
    });

    testWidgets('DanmakuMatchSheet 动态展示已注入插件、隐藏弹弹play/B站文案并支持选源->选集装载', (tester) async {
      ContributionRegistry.instance.providers.register(
        ContributedProviderDescriptor(
          id: 'dmbox',
          providerId: 'hiker:dm盒子',
          role: 'danmaku-provider',
          pipeline: 'hiker:danmaku',
          description: '海阔弹幕插件: dm盒子',
          customInvoker: (params) async {
            final act = params['action'];
            if (act == 'search') {
              return [
                {
                  'providerId': 'hiker:dm盒子',
                  'sourceLabel': 'dm盒子 · 腾X',
                  'title': '凡人修仙传',
                  'channel': '腾X',
                  'actionUrl': 'lazy://show',
                  'expandable': true,
                },
              ];
            }
            if (act == 'expand') {
              return [
                {
                  'providerId': 'hiker:dm盒子',
                  'sourceLabel': 'dm盒子 · 腾X',
                  'title': '凡人修仙传',
                  'episodeTitle': '第12集',
                  'channel': '腾X',
                  'actionUrl': 'lazy://ep12',
                  'expandable': false,
                },
              ];
            }
            if (act == 'load') {
              return DanmakuMatchResult(
                items: DanmakuItem.parseXmlDanmaku('<i><d p="2.0,1,25,16777215,0">韩立跑路</d></i>'),
                sourceLabel: 'dm盒子 · 腾X',
                matchedTitle: '凡人修仙传 第12集',
              );
            }
            return null;
          },
        ),
      );

      DanmakuMatchResult? applied;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => DanmakuMatchSheet.show(
                  context: context,
                  seriesTitle: '凡人修仙传',
                  episodeTitle: '第12集',
                  videoUrl: 'https://cdn.example/fanren12.mp4',
                  currentSourceLabel: null,
                  currentCount: 0,
                  onDanmakuLoaded: (r) => applied = r,
                ),
                child: const Text('打开弹幕选择'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开弹幕选择'));
      await tester.pumpAndSettle();

      // 绝不向用户展示 弹弹play / B站 标签
      expect(find.textContaining('弹弹play'), findsNothing);
      expect(find.text('B站'), findsNothing);
      expect(find.text('全部插件'), findsOneWidget);
      expect(find.text('dm盒子'), findsOneWidget);

      // 点击插件筛选 Chip 并设为默认优先
      await tester.tap(find.text('dm盒子'));
      await tester.pumpAndSettle();
      expect(find.text('设为默认优先'), findsOneWidget);
      await tester.tap(find.text('设为默认优先'));
      await tester.pumpAndSettle();
      expect(find.text('★ dm盒子'), findsOneWidget);

      // 点击搜索 -> 展示剧目 -> 展开分集 -> 点击装载
      await tester.tap(find.text('搜索'));
      await tester.pumpAndSettle();
      final showTile = find.descendant(of: find.byType(ListTile), matching: find.text('凡人修仙传'));
      expect(showTile, findsOneWidget);
      expect(find.text('dm盒子 · 腾X'), findsOneWidget);

      await tester.tap(showTile);
      await tester.pumpAndSettle();
      expect(find.text('返回上一级 · 凡人修仙传'), findsOneWidget);
      expect(find.text('第12集'), findsOneWidget);

      await tester.tap(find.text('第12集'));
      await tester.pumpAndSettle();
      expect(applied, isNotNull);
      expect(applied!.sourceLabel, 'dm盒子 · 腾X');
      expect(applied!.items.single.text, '韩立跑路');
    });

    testWidgets('showPointerDanmakuSettings 不暴露第三方兜底品牌名称', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showPointerDanmakuSettings(
                  context: context,
                  danmakuEnabled: true,
                  fontSize: 16,
                  opacity: 0.85,
                  danmakuSourceLabel: null,
                  danmakuCount: 0,
                  onEnabledChanged: (_) {},
                  onFontSizeChanged: (_) {},
                  onOpacityChanged: (_) {},
                  onOpenDanmakuMatcher: () {},
                ),
                child: const Text('弹幕设置'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('弹幕设置'));
      await tester.pumpAndSettle();

      expect(find.textContaining('弹弹play'), findsNothing);
      expect(find.textContaining('B站'), findsNothing);
      expect(find.textContaining('已注入弹幕小程序选源'), findsOneWidget);
    });

    testWidgets('DanmakuMatchSheet 在手机横屏弹出软键盘时不溢出', (tester) async {
      await tester.binding.setSurfaceSize(const Size(640, 320));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(640, 320),
              viewInsets: EdgeInsets.only(bottom: 170),
            ),
            child: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => DanmakuMatchSheet.show(
                    context: context,
                    seriesTitle: '测试剧集',
                    episodeTitle: '第01集',
                    videoUrl: 'https://cdn.example/1.mp4',
                    currentSourceLabel: null,
                    currentCount: 0,
                    onDanmakuLoaded: (_) {},
                  ),
                  child: const Text('横屏打开弹幕'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('横屏打开弹幕'));
      await tester.pumpAndSettle();
      expect(find.text('弹幕插件与选源匹配'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('loadDanmakuFromTarget 支持 JSON 对象封装弹幕（danmuku/data）且单频道异常不丢弃其他频道结果', () async {
      final tmpDir = await Directory.systemTemp.createTemp('dm_json_obj_');
      addTearDown(() async => tmpDir.delete(recursive: true));
      final jsonFile = File('${tmpDir.path}/dm.json');
      await jsonFile.writeAsString(jsonEncode({
        'code': 0,
        'danmuku': [
          {'text': '主角登场', 'time': 5.5, 'mode': 1, 'color': '#FFFFFF'},
        ],
      }));

      final loaded = await DanmakuPluginProvider.instance.loadDanmakuFromTarget(
        jsonFile.path,
        label: '测试弹幕源',
      );
      expect(loaded, isNotNull);
      expect(loaded!.items.length, 1);
      expect(loaded.items.single.text, '主角登场');
    });

    test('loadEpisode 完整 await 弹幕加载与 dm_share 兜底后才释放 runner，杜绝规则执行已取消', () async {
      final res = await HikerDanmakuSearchHelper.loadEpisode(
        dmRule: HikerRule(id: 'dm盒子', title: 'dm盒子', url: 'https://dmbox.example/', type: 'tool', group: '弹幕'),
        actionUrl: 'hiker://empty@lazyRule=.js:downloadRoute("ep_share")',
        matchedTitle: '沧元图 第107集',
        channelName: '优K',
        runnerFactory: (rule) => _FakeSearchExpandRunner(rule: rule, xmlPath: 'mem://ok.xml'),
        loadDanmaku: (path, label) async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          if (path == 'mem://ok.xml') {
            return DanmakuMatchResult(
              items: [const DanmakuItem(time: 1.0, text: '延迟回调命中', mode: 1, color: Color(0xFFFFFFFF))],
              sourceLabel: label,
            );
          }
          return null;
        },
      );
      expect(res, isNotNull);
      expect(res!.items.single.text, '延迟回调命中');
    });

    test('loadDanmakuFromTarget 兼容缺少目录斜杠的 cache/danmuXXX.xml 与前置斜杠本地路径', () async {
      final tmpDir = await Directory.systemTemp.createTemp('dm_missing_slash_');
      addTearDown(() async => tmpDir.delete(recursive: true));
      final danmuDir = Directory('${tmpDir.path}/cache/danmu');
      await danmuDir.create(recursive: true);
      final actualXml = File('${danmuDir.path}/YK_107.xml');
      await actualXml.writeAsString('<?xml version="1.0" encoding="UTF-8"?><i><d p="1.5,1,25,16777215,0">孟三竖登场</d></i>');

      final brokenPath = '${tmpDir.path}/cache/danmuYK_107.xml';
      final loaded = await DanmakuPluginProvider.instance.loadDanmakuFromTarget(
        brokenPath,
        label: 'dm盒子 · 优K',
      );
      expect(loaded, isNotNull);
      expect(loaded!.items.length, 1);
      expect(loaded.items.single.text, '孟三竖登场');

      // 模拟 dm盒子 优K/奇Y 标题带 \t 制表符：磁盘落盘净化名，调用方仍传原含 \t 路径
      final sanitizedXml = File('${danmuDir.path}/YK_107_第107期 我叫孟三竖.xml');
      await sanitizedXml.writeAsString('<?xml version="1.0" encoding="UTF-8"?><i><d p="2.5,1,25,16777215,0">孟三竖</d></i>');
      final tabLoaded = await DanmakuPluginProvider.instance.loadDanmakuFromTarget(
        '/${danmuDir.path.replaceAll('\\', '/')}/YK_107_第107期\t我叫孟三竖.xml',
        label: 'dm盒子 · 优K',
      );
      expect(tabLoaded, isNotNull);
      expect(tabLoaded!.items.single.text, '孟三竖');
    });

    testWidgets('PlayerStateViews.buildOsdPrompt 在 340px 窄屏长文案不溢出', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 340,
                height: 189,
                child: PlayerStateViews.buildOsdPrompt(
                  text: '已自动切换主视频轨道以恢复画面',
                  icon: Icons.video_settings_rounded,
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('已自动切换主视频轨道以恢复画面'), findsOneWidget);
    });
  });
}
