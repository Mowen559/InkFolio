import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/router/action/action_loading_overlay.dart';
import 'package:deepcloud_mobile/core/router/action/action_script_result_dispatcher.dart';
import 'package:deepcloud_mobile/core/router/action_script_handler.dart';
import 'package:deepcloud_mobile/core/router/hiker_action.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('ActionScriptHandler 返回 hiker://empty 时应原地不动，不得触发 onUpdateItems 或 onRefresh', (tester) async {
    int refreshCalls = 0;
    int updateItemsCalls = 0;

    final rule = HikerRule(
      id: 'test_empty_noop',
      title: '测试空协议',
      author: 'DeepCloud',
      version: '1',
      url: 'https://example.com',
      colType: 'movie_1',
    );
    final item = RuleItem(title: '搜索', url: 'hiker://empty@lazyRule=.js:"hiker://empty"');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () {
                ActionScriptHandler.executeScriptAndDispatch(
                  context: context,
                  code: 'return "hiker://empty";',
                  inputVal: 'test',
                  rule: rule,
                  item: item,
                  currentUrl: 'https://example.com',
                  dispatchClick: HikerActionDispatcher.dispatchClick,
                  extractPageParams: HikerActionDispatcher.extractPageParams,
                  onVarChanged: (_, __) {},
                  onRefresh: () {
                    refreshCalls++;
                  },
                  onPlayVideo: (_, __) {},
                  onUpdateItems: (_) {
                    updateItemsCalls++;
                  },
                );
              },
              child: const Text('run'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('run'));
    await tester.pumpAndSettle();

    expect(refreshCalls, 0);
    expect(updateItemsCalls, 0);
  });

  testWidgets('ActionScriptResultDispatcher 收到可导航子页面协议时应转发 dispatchClick，不得丢弃并误刷页面', (tester) async {
    int refreshCalls = 0;
    String? dispatchedUrl;
    String? dispatchedRuleTitle;

    final rule = HikerRule(
      id: 'quark_rule',
      title: 'Quark.简',
      author: 'DeepCloud',
      version: '1',
      url: 'https://pan.quark.cn',
      colType: 'movie_1',
    );
    final item = RuleItem(title: '功能', url: 'hiker://empty');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () {
                ActionScriptResultDispatcher.dispatch(
                  context: context,
                  jsResult: [RuleItem(title: '个人账号管理', url: 'hiker://page/account')],
                  rule: rule,
                  item: item,
                  currentUrl: 'hiker://page/quarkList',
                  loading: ActionLoadingOverlay(),
                  didTriggerBack: false,
                  didTriggerRefresh: false,
                  hasUiActions: false,
                  invalidatePoolOnRefresh: true,
                  dispatchClick: ({
                    required context,
                    required item,
                    required rule,
                    required onVarChanged,
                    required onRefresh,
                    required onPlayVideo,
                    onBack,
                    onUpdateItems,
                    onReplaceSingleItem,
                    onUiAction,
                    onForwardSubpage,
                    onForwardDetail,
                    onSwitchRule,
                    currentUrl,
                    currentHtml,
                    currentItems,
                  }) async {
                    dispatchedUrl = item.url;
                    dispatchedRuleTitle = rule.title;
                  },
                  onVarChanged: (_, __) {},
                  onRefresh: () {
                    refreshCalls++;
                  },
                  onPlayVideo: (_, __) {},
                );
              },
              child: const Text('dispatch'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('dispatch'));
    await tester.pumpAndSettle();

    expect(dispatchedUrl, 'hiker://page/account');
    expect(dispatchedRuleTitle, 'Quark.简');
    expect(refreshCalls, 0);
  });
}
