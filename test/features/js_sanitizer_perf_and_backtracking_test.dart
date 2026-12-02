import 'dart:convert';
import 'package:deepcloud_mobile/core/engine/bridge/js_code_sanitizer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('JsCodeSanitizer linear-time scanning and anti-backtracking tests', () {
    test('handles 150KB inline Base64 closure payload in milliseconds without O(N^2) backtracking', () {
      final largeBase64 = base64Encode(utf8.encode('payload_' * 15000));
      expect(largeBase64.length, greaterThan(150000));

      final script = '''
((tag, encodedCfg) => {
  const cfg = JSON.parse(base64Decode(encodedCfg));
  function helper(x) {
    let x = String(x || '');
    return x + ':' + tag;
  }
  const mapper = item => {
    let item = helper(item);
    return item;
  };
  const fakeInString = "function f(z) { let z = 1; } const a = 2; [k, v] => k";
  return mapper(cfg.url) + '|' + fakeInString.length;
})("demo", "$largeBase64")
''';

      final sw = Stopwatch()..start();
      final healed = JsCodeSanitizer.healParameterRedefinitions(script);
      final sanitized = JsCodeSanitizer.sanitizeCodeBeforeEval(healed);
      final hasTopReturn = JsCodeSanitizer.hasTopLevelReturn(sanitized);
      final normalized = JsCodeSanitizer.safeNormalizeDeclarations(sanitized);
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(200));
      expect(hasTopReturn, isFalse);
      expect(healed, contains("x = String(x || '');"));
      expect(healed, isNot(contains("let x = String(x || '');")));
      expect(healed, contains("item = helper(item);"));
      expect(healed, isNot(contains("let item = helper(item);")));
      // String literals must stay completely untouched
      expect(
        normalized,
        contains('"function f(z) { let z = 1; } const a = 2; [k, v] => k"'),
      );
      expect(normalized, contains('"$largeBase64"'));
      expect(normalized, contains('var cfg = JSON.parse'));
    });

    test('hasTopLevelReturn distinguishes top-level return from IIFE and trailing statements', () {
      expect(
        JsCodeSanitizer.hasTopLevelReturn('(() => { return "ok"; })()'),
        isFalse,
      );
      expect(
        JsCodeSanitizer.hasTopLevelReturn('(() => { return 1; })(); return "outer";'),
        isTrue,
      );
      expect(
        JsCodeSanitizer.hasTopLevelReturn('const s = "return 123;";'),
        isFalse,
      );
    });

    test('healDestructuringArrowFunctions ignores strings and wraps bare patterns', () {
      const code = 'const txt = "[a, b] => a"; const fn = [a, b] => a + b; const fn2 = {x, y} => x;';
      final res = JsCodeSanitizer.healDestructuringArrowFunctions(code);
      expect(res, contains('const txt = "[a, b] => a";'));
      expect(res, contains('([a, b]) => a + b'));
      expect(res, contains('({x, y}) => x'));
    });
  });
}
