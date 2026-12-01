import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine/js_engine_code_executor.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/sandbox_ui_actions_script.dart';
import 'package:deepcloud_mobile/core/engine/shims/dom_and_media_shim.dart';
import 'package:deepcloud_mobile/core/player/player_launch_guard.dart';
import 'package:deepcloud_mobile/presentation/components/image/adaptive_hiker_cover.dart';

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
