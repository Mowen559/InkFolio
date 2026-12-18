import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/player/danmaku/hiker_danmaku_search_helper.dart';
import 'package:deepcloud_mobile/core/player/danmaku_plugin_provider.dart';
import 'package:deepcloud_mobile/core/player/danmaku_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

class _SlowEpisodeRunner extends HikerIsolateRunner {
  _SlowEpisodeRunner({required super.rule, required this.path});

  final String path;
  bool disposed = false;

  @override
  Future<void> initSandbox({
    required String currentUrl,
    int page = 1,
    String keyword = '',
    String input = '',
    String myCate = '',
    int? myIndex,
    String? initialHtml,
    Map<String, dynamic>? initialPageParams,
    String myType = 'home',
    List<RuleItem>? initialItems,
    bool prefetchUrl = true,
    Map<String, String>? initialVariablesOverride,
  }) async {}

  @override
  Future<List<RuleItem>> executeCode(String code,
      {bool fromAction = false}) async {
    await Future<void>.delayed(const Duration(seconds: 12, milliseconds: 100));
    if (disposed) throw StateError('规则执行已取消');
    return [RuleItem(title: path, url: path)];
  }

  @override
  void recycleOrDispose() => disposed = true;

  @override
  void dispose() => disposed = true;
}

void main() {
  test(
    '分集动作超过旧12秒上限后仍能等待并装载弹幕',
    () async {
      final rule = HikerRule(
        id: 'dm盒子',
        title: 'dm盒子',
        url: 'hiker://empty',
        type: 'tool',
      );
      final runner = _SlowEpisodeRunner(rule: rule, path: 'mem://slow_ep.xml');
      final result = await HikerDanmakuSearchHelper.loadEpisode(
        dmRule: rule,
        actionUrl: 'hiker://empty@lazyRule=.js:downloadRoute("slow_ep")',
        matchedTitle: '斗破苍穹 第3季_1',
        channelName: '腾X',
        runnerFactory: (_) => runner,
        loadDanmaku: (path, label) async {
          expect(path, runner.path);
          return DanmakuMatchResult(
            items: [
              const DanmakuItem(
                time: 1,
                text: '延迟动作已装载',
                mode: 1,
                color: Color(0xFFFFFFFF),
              ),
            ],
            sourceLabel: label,
          );
        },
      );

      expect(result?.items.single.text, '延迟动作已装载');
      expect(runner.disposed, isTrue);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
