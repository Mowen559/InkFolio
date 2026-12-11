import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolated_script.dart';

void main() {
  test('P0 native engine bootstrap accepts interrupt and memory limits', () {
    if (!DslIsolatedScript.supported) {
      expect(DslIsolatedScript.supported, isFalse);
      return;
    }
    final runtime = QuickJsRuntime2(
      timeout: 3000,
      memoryLimit: DslIsolatedScript.hasMemoryLimit ? 32 * 1024 * 1024 : null,
    );
    runtime.dispose();
  });
  test('P0 native isolated script has no host globals or constructor escape', () async {
    if (!DslIsolatedScript.supported) {
      await expectLater(DslIsolatedScript.execute('return 1;', {}, null),
          throwsA(predicate((e) => e.toString().contains('SCRIPT_RUNTIME_UNAVAILABLE'))));
      return;
    }
    final value = await DslIsolatedScript.execute(
        'return [typeof process, typeof require, typeof window, ({}).constructor.constructor("return typeof process")()];', {}, null);
    expect(value, ['undefined', 'undefined', 'undefined', 'undefined']);
  });

  test('P0 native infinite loop terminates and next invocation recovers', () async {
    if (!DslIsolatedScript.supported) {
      await expectLater(DslIsolatedScript.execute('while(true){}', {}, null),
          throwsA(predicate((e) => e.toString().contains('SCRIPT_RUNTIME_UNAVAILABLE'))));
      return;
    }
    await expectLater(DslIsolatedScript.execute('while(true){}', {}, null, timeoutMs: 100), throwsStateError);
    expect(await DslIsolatedScript.execute('return params.value;', {'value': 42}, null), 42);
  });

  test('P0 native pending promise is terminated on cancellation', () async {
    if (!DslIsolatedScript.supported) {
      await expectLater(DslIsolatedScript.execute('return await new Promise(() => {});', {}, null),
          throwsA(predicate((e) => e.toString().contains('SCRIPT_RUNTIME_UNAVAILABLE'))));
      return;
    }
    final cancel = CancelToken();
    final pending = DslIsolatedScript.execute('return await new Promise(() => {});', {}, null, cancelToken: cancel);
    cancel.cancel();
    await expectLater(pending, throwsStateError);
    expect(await DslIsolatedScript.execute('return 7;', {}, null), 7);
  });
}
