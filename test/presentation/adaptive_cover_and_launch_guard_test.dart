import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine/js_engine_code_executor.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/sandbox_ui_actions_script.dart';
import 'package:deepcloud_mobile/core/engine/shims/dom_and_media_shim.dart';
import 'package:deepcloud_mobile/core/engine/shims/host_bridge_shim.dart';
import 'package:deepcloud_mobile/core/engine/shims/java_chaquopy_shim.dart';
import 'package:deepcloud_mobile/core/engine/shims/lifecycle_and_proxy_shim.dart';
import 'package:deepcloud_mobile/core/player/player_launch_guard.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/image/adaptive_hiker_cover.dart';
import 'package:deepcloud_mobile/presentation/components/image/cover_group_aspect_coordinator.dart';

void main() {
  test('AdaptiveHikerCover adapts list and grid dimensions for 16:9 landscape covers without cropping portraits', () {
    // 16:9 横图 -> 列表切为 148x92，网格切为 ~1.77
    expect(AdaptiveHikerCover.resolveListWidth(16 / 9), 148);
    expect(AdaptiveHikerCover.resolveListHeight(16 / 9), 92);
    expect(AdaptiveHikerCover.resolveGridAspectRatio(16 / 9, 0.72), closeTo(1.777, 0.01));

    // 竖版海报 -> 维持 95x130 与 0.72
    expect(AdaptiveHikerCover.resolveListWidth(0.68, preferPortrait: true), 95);
    expect(AdaptiveHikerCover.resolveListHeight(0.68, preferPortrait: true), 130);
    expect(AdaptiveHikerCover.resolveGridAspectRatio(0.68, 0.72), 0.72);
  });

  test('CoverGroupAspectController enforces uniform group ratio by majority consensus', () async {
    CoverGroupAspectRegistry.clear();
    // 1) 单张横图先到达时不闪跳，维持 0.72
    expect(CoverGroupAspectController.computeConsensusRatio([16 / 9], 0.72), 0.72);
    // 2) 横竖混排（竖图占多数或 1:1）维持 0.72，整组不参差
    expect(CoverGroupAspectController.computeConsensusRatio([16 / 9, 0.70, 0.68], 0.72), 0.72);
    expect(CoverGroupAspectController.computeConsensusRatio([16 / 9, 0.72], 0.72), 0.72);
    // 3) 多数横图时整组统一切换到横版中位数
    expect(
      CoverGroupAspectController.computeConsensusRatio([16 / 9, 1.6, 0.72], 0.72),
      closeTo((16 / 9 + 1.6) / 2, 0.01),
    );
    // 4) 多数方图时整组统一切换到 1.0
    expect(
      CoverGroupAspectController.computeConsensusRatio([1.0, 1.02, 0.72], 0.72),
      closeTo(1.01, 0.01),
    );

    // 5) 控制器异步微任务同步通知
    final ctrl = CoverGroupAspectRegistry.obtain('test-group', defaultAspectRatio: 0.72);
    ctrl.reportRatio('https://a.test/1.jpg', 16 / 9);
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.value, 0.72);
    ctrl.reportRatio('https://a.test/2.jpg', 16 / 9);
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.value, closeTo(1.777, 0.01));
  });

  test('CoverGroupAspectController 同组只允许首张探测，失败释放后可重试', () {
    final ctrl = CoverGroupAspectController();
    expect(ctrl.hasSamples, isFalse);
    expect(ctrl.claimProbe(), isTrue);
    expect(ctrl.claimProbe(), isFalse);
    ctrl.releaseProbe();
    expect(ctrl.claimProbe(), isTrue);
    ctrl.reportRatio('https://a.test/1.jpg', 0.72);
    expect(ctrl.hasSamples, isTrue);
  });

  test('ColTypeResolver.resolveCoverGroupKeys groups contiguous poster grids across blank spacers', () {
    final items = [
      RuleItem(title: '热门剧集', url: 'hiker://empty', colType: ArticleColType.header),
      RuleItem(title: '剧1', url: '1', img: 'https://a/1.jpg', colType: ArticleColType.movie3),
      RuleItem(title: '', url: '', colType: ArticleColType.blankBlock),
      RuleItem(title: '剧2', url: '2', img: 'https://a/2.jpg', colType: ArticleColType.movie3),
      RuleItem(title: '最新电影', url: 'hiker://empty', colType: ArticleColType.text1),
      RuleItem(title: '影1', url: '3', img: 'https://a/3.jpg', colType: ArticleColType.movie3),
    ];

    final keys = ColTypeResolver.resolveCoverGroupKeys(items);
    expect(keys[0], isNull);
    expect(keys[1], isNotNull);
    expect(keys[2], isNull);
    expect(keys[3], keys[1]);
    expect(keys[4], isNull);
    expect(keys[5], isNotNull);
    expect(keys[5], isNot(keys[1]));
  });

  test('movie_2 gets no cover group key so each card adapts to its own image aspect ratio', () {
    final items = [
      RuleItem(title: '电影3 A', url: '1', img: 'https://a/1.jpg', colType: ArticleColType.movie3),
      RuleItem(title: '电影2 A', url: '2', img: 'https://a/2.jpg', colType: ArticleColType.movie2),
      RuleItem(title: '电影2 B', url: '3', img: 'https://a/3.jpg', colType: ArticleColType.movie2),
      RuleItem(title: '电影3 B', url: '4', img: 'https://a/4.jpg', colType: ArticleColType.movie3),
    ];
    final keys = ColTypeResolver.resolveCoverGroupKeys(items);
    expect(keys[0], isNotNull);
    expect(keys[1], isNull);
    expect(keys[2], isNull);
    expect(keys[3], isNotNull);
    expect(keys[3], isNot(keys[0]));
  });

  test('HikerHostBridgeShim & shims delegate to single-source HikerCoreShim without duplicating logic', () {
    final hostShim = HikerHostBridgeShim.build();
    expect(hostShim, contains('global.__hostBridge'));
    expect(hostShim, contains('__native_getFileMtime'));
    expect(hostShim, contains('__native_setLastChapterRule'));

    final javaShim = HikerJavaChaquopyShim.build();
    expect(javaShim, contains('HikerCoreShim.attachJavaReflectionStubs'));
    expect(javaShim, contains('global.CALLBACK_KEY'));
    expect(javaShim, contains('method_setLastChapterRule'));

    final lifeShim = HikerLifecycleAndProxyShim.build();
    expect(lifeShim, contains('HikerCoreShim.createFetchCache'));
    expect(lifeShim, isNot(contains('__fetchCache_')));
  });

  test('PlayerLaunchGuard isolates dedupeKey locks so different items never swallow each other clicks', () async {
    PlayerLaunchGuard.resetForTest();
    final completerA = Completer<void>();
    var ranA = false;
    var ranB = false;

    final futureA = PlayerLaunchGuard.runGuardedAction(
      dedupeKey: 'rule|itemA|urlA',
      () async {
        ranA = true;
        await completerA.future;
      },
    );

    // 同条目并发点击被拦截
    final dupA = await PlayerLaunchGuard.runGuardedAction(
      dedupeKey: 'rule|itemA|urlA',
      () async => 'dup',
    );
    expect(dupA, isNull);

    // 不同条目立即放行，不被 A 阻塞
    final resB = await PlayerLaunchGuard.runGuardedAction(
      dedupeKey: 'rule|itemB|urlB',
      () async {
        ranB = true;
        return 'okB';
      },
    );
    expect(ranA, isTrue);
    expect(ranB, isTrue);
    expect(resB, 'okB');

    completerA.complete();
    await futureA;
  });

  test('SandboxUiActionsScript UI builtins are single source without post-shim overrides', () {
    final script = SandboxUiActionsScript.build();
    expect(script, contains('__clickedItem'));
    expect(script, contains('_normalizeFoundItem'));
    expect(script, contains('global._findItem = findItem'));

    final shim = HikerDomAndMediaShim.build();
    for (final fn in ['findItem', '_findItem', 'findItemsByCls', '_findItemsByCls', 'updateItem', 'deleteItem', 'hasItem', 'be']) {
      expect(shim, isNot(contains('global.$fn = function')), reason: 'HikerDomAndMediaShim must not overwrite $fn');
      expect(shim, isNot(contains('window.$fn = function')), reason: 'HikerDomAndMediaShim must not overwrite window.$fn');
    }
    expect(shim, contains('global._findItem = global.findItem'));
  });

  test('JsEngineCodeExecutor.formatSourceLineContext slices bounded source lines around error line', () {
    const source = 'var a = 1;\nvar b = 2;\nvar c = 3;\nvar x = undefined.match(/a/);\nvar d = 4;\nvar e = 5;\nvar f = 6;';
    final ctx = JsEngineCodeExecutor.formatSourceLineContext(
      source,
      stackOrError: 'TypeError: cannot read property "match"\n    at <anonymous> (<input>:4)',
    );
    expect(ctx, contains('[异常行上下文 L4]'));
    expect(ctx, contains('   2 | var b = 2;'));
    expect(ctx, contains('>> 4 | var x = undefined.match(/a/);'));
    expect(ctx, contains('   6 | var e = 5;'));
    expect(ctx, isNot(contains('var a = 1;')));
    expect(ctx, isNot(contains('var f = 6;')));
    expect(JsEngineCodeExecutor.formatSourceLineContext(source), isEmpty);
  });
}
