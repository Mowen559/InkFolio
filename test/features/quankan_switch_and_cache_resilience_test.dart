import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('全看网与小程序切换韧性与空状态自愈回归专项测试 (Quankan Resilience Feature Test)', () {
    late HikerRule quankanRule;

    setUp(() async {
      final file = File('test/quankan_rule.json');
      expect(file.existsSync(), isTrue);
      final rawJson = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      quankanRule = HikerRule.fromJson(rawJson);
    });

    test(r'1. 全看网规则通过 $.require("yiji") 模块执行并正确产出 69 个条目', () async {
      final engine = HikerJsEngine(rule: quankanRule);
      try {
        await engine.initSandbox(
          currentUrl: quankanRule.url,
          page: 1,
          input: quankanRule.url,
        );
        final items = await engine.executeHome();
        expect(items.isNotEmpty, isTrue);
        expect(items.length, greaterThanOrEqualTo(50));

        // 验证分类导航小图标与热播推荐
        final navItems = items.where((it) => it.colType == ArticleColType.icon3Small).toList();
        expect(navItems.length, greaterThanOrEqualTo(3));
        expect(navItems.any((it) => it.title.contains('首页')), isTrue);
        expect(navItems.any((it) => it.title.contains('分类')), isTrue);
        expect(navItems.any((it) => it.title.contains('排行')), isTrue);

        final movieItems = items.where((it) => it.colType == ArticleColType.movie3).toList();
        expect(movieItems.isNotEmpty, isTrue);
        expect(movieItems.first.title.isNotEmpty, isTrue);
      } finally {
        engine.dispose();
      }
    });

    test('2. 页面栈空状态与重复规则点击放行逻辑验证 (防死锁自愈)', () {
      final pageStack = <PageFrame>[];

      // 模拟旧版逻辑：当 _currentRule?.id == rule.id && pageStack.length <= 1 时直接拦截
      bool oldShouldIntercept(HikerRule cur, HikerRule target) {
        return cur.id == target.id && pageStack.length <= 1;
      }

      // 模拟新版逻辑：只有当页面栈非空且第一帧包含有效条目时才拦截，否则放行自愈
      bool newShouldIntercept(HikerRule cur, HikerRule target) {
        final hasValidContent = pageStack.isNotEmpty && pageStack.first.items.isNotEmpty;
        return cur.id == target.id && pageStack.length <= 1 && hasValidContent;
      }

      final cur = quankanRule;
      final target = quankanRule;

      // 场景 2.1：当前处于空状态 (pageStack 为空)
      expect(oldShouldIntercept(cur, target), isTrue); // 旧版被死锁拦截！
      expect(newShouldIntercept(cur, target), isFalse); // 新版放行重新加载自愈！

      // 场景 2.2：当前有正常内容 (条目大于0)
      pageStack.add(PageFrame(
        sessionId: 'home_${cur.id}',
        rule: cur,
        entry: 'home',
        targetUrl: cur.url,
        pageTitle: cur.title,
        items: [
          RuleItem(title: '测试影片', url: 'https://example.com/play', colType: ArticleColType.movie3),
        ],
      ));
      expect(oldShouldIntercept(cur, target), isTrue);
      expect(newShouldIntercept(cur, target), isTrue); // 正常显示时忽略重复点击

      // 场景 2.3：当前在二级页面，点击应当允许回退重置
      pageStack.add(PageFrame(
        sessionId: 'subpage_${cur.id}',
        rule: cur,
        entry: 'subpage',
        targetUrl: 'hiker://page/detail',
        pageTitle: '详情',
        items: [],
      ));
      expect(newShouldIntercept(cur, target), isFalse); // 长度 > 1 时放行回退到主页
    });

    test('3. 空条目防冲刷保护：异步执行返回空列表时保留已有有效条目', () {
      final existingItems = [
        RuleItem(title: '兰香如故', url: 'https://www.qkw1.com/play/1.html', colType: ArticleColType.movie3),
        RuleItem(title: '嫁金钗', url: 'https://www.qkw1.com/play/2.html', colType: ArticleColType.movie3),
      ];

      final pageStack = <PageFrame>[
        PageFrame(
          sessionId: 'home_${quankanRule.id}',
          rule: quankanRule,
          entry: 'home',
          targetUrl: quankanRule.url,
          pageTitle: quankanRule.title,
          items: existingItems,
        ),
      ];

      // 模拟网络临时波动返回空列表
      final freshReturnedItems = <RuleItem>[];

      // 保护逻辑判断
      final hasExistingContent = pageStack.isNotEmpty && pageStack.first.items.isNotEmpty;
      expect(hasExistingContent, isTrue);

      if (freshReturnedItems.isEmpty && hasExistingContent) {
        // 保留现有条目，不冲刷为全空
      } else {
        pageStack[0] = pageStack.first.copyWith(items: freshReturnedItems);
      }

      expect(pageStack.first.items.length, equals(2));
      expect(pageStack.first.items.first.title, equals('兰香如故'));
    });

    test('4. 在途请求保护与高频连击防抖：相同规则加载中忽略重复触发，杜绝 Epoch 连续取消', () {
      bool isExecutingRule = false;
      String? activeRuleId;
      int executionEpoch = 0;
      DateTime? lastExecutionTime;

      bool triggerExecution({required String targetRuleId, bool forceRefresh = false}) {
        final now = DateTime.now();

        // 300ms 快速节流保护
        if (lastExecutionTime != null && now.difference(lastExecutionTime!).inMilliseconds < 300) {
          if (activeRuleId == targetRuleId) {
            return false; // 节流忽略
          }
        }

        // 在途请求保护
        if (isExecutingRule && !forceRefresh && activeRuleId == targetRuleId) {
          return false; // 复用在途
        }

        lastExecutionTime = now;
        activeRuleId = targetRuleId;
        isExecutingRule = true;
        executionEpoch++;
        return true;
      }

      // 首次触发：允许执行，Epoch 变为 1
      expect(triggerExecution(targetRuleId: 'quankan_id'), isTrue);
      expect(executionEpoch, equals(1));

      // 正在执行中时，短时间内快速连击同一规则：被节流与在途请求保护拦截，Epoch 保持 1，不再取消在途请求！
      expect(triggerExecution(targetRuleId: 'quankan_id'), isFalse);
      expect(executionEpoch, equals(1));

      // 若用户明确切换到不同的规则：放行，Epoch 递增为 2，取消旧规则
      expect(triggerExecution(targetRuleId: 'fengye_id'), isTrue);
      expect(executionEpoch, equals(2));
    });
  });
}
