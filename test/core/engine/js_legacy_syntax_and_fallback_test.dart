import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/bridge/js_code_sanitizer.dart';
import 'package:deepcloud_mobile/core/engine/bridge/js_legacy_syntax_repairer.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/media_webview_tile.dart';

void main() {
  group('JsLegacySyntaxRepairer & JsCodeSanitizer', () {
    test('repairs single-statement if/else let without modifying strings', () {
      const src = '''
var note = "if (x) let a = 1";
if (ok) let a = 10;
else let b = 20;
''';
      final repaired = JsLegacySyntaxRepairer.repairBeforeEval(src);
      expect(repaired, contains('if (ok) var a = 10;'));
      expect(repaired, contains('else var b = 20;'));
      expect(repaired, contains('"if (x) let a = 1"'));
    });

    test('strips duplicate lexical declaration in same block scope', () {
      const src = '''
function f() {
  let x = 1;
  let x = 2;
  return x;
}
''';
      final repaired = JsCodeSanitizer.sanitizeCodeBeforeEval(src);
      expect('let x'.allMatches(repaired).length, equals(1));
      expect(repaired, contains('x = 2;'));
    });

    test('repairs direct eval lexical bindings only in non-strict mode', () {
      const nonStrict = 'eval(" let a = 1;")';
      expect(
        JsLegacySyntaxRepairer.repairDirectEvalBindings(nonStrict),
        equals('eval(" var a = 1;")'),
      );

      const strict = '"use strict"; eval("let a = 1;")';
      expect(
        JsLegacySyntaxRepairer.repairDirectEvalBindings(strict),
        equals(strict),
      );
    });
  });

  group('MediaWebviewTile missing local HTML widget fallback', () {
    tearDown(() {
      MediaWebviewTile.debugLocalHtmlExistsOverride = null;
      MediaWebviewTile.debugWebviewBuilderOverride = null;
    });

    testWidgets('degrades missing local html widget with title to native placeholder without invoking webview', (tester) async {
      var webviewBuilt = false;
      MediaWebviewTile.debugLocalHtmlExistsOverride = (_) => false;
      MediaWebviewTile.debugWebviewBuilderOverride = (_, __, ___) {
        webviewBuilt = true;
        return const SizedBox.shrink();
      };

      final item = RuleItem(
        title: '精选轮播',
        url: 'hiker://files/rules/Carousel.html',
        colType: ArticleColType.x5WebviewSingle,
      );

      expect(MediaWebviewTile.isMissingLocalHtmlWidget(item), isTrue);
      expect(MediaWebviewTile.isFullBleedWebviewItem(item), isFalse);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => MediaWebviewTile.buildEmbeddedWebviewItem(ctx, item, null),
            ),
          ),
        ),
      );

      expect(webviewBuilt, isFalse);
      expect(find.text('精选轮播'), findsOneWidget);
    });

    test('keeps full-bleed webview enabled when local html file exists', () {
      MediaWebviewTile.debugLocalHtmlExistsOverride = (_) => true;
      final item = RuleItem(
        title: '精选轮播',
        url: 'hiker://files/rules/Carousel.html',
        colType: ArticleColType.x5WebviewSingle,
      );
      expect(MediaWebviewTile.isMissingLocalHtmlWidget(item), isFalse);
      expect(MediaWebviewTile.isFullBleedWebviewItem(item), isTrue);
    });
  });
}
