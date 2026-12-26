import 'package:deepcloud_mobile/core/engine/bridge/native_java_host.dart';
import 'package:deepcloud_mobile/core/engine/bridge/rule_capability_classifier.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RuleCapabilityClassifier', () {
    test('classifies pure JS rules', () {
      final report = RuleCapabilityClassifier.classify(
        'const items = pdfa(html, ".list"); setResult(items);',
      );
      expect(report.tier, RuleCapabilityTier.pureJs);
      expect(report.prefersNativeRhino, isFalse);
      expect(report.needsX5WebView, isFalse);
    });

    test('classifies java stdlib rules', () {
      final report = RuleCapabilityClassifier.classify(
        'var c = javax.crypto.Cipher.getInstance("AES/CTR/NoPadding");'
        'var b = new java.math.BigInteger("12345");',
      );
      expect(report.tier, RuleCapabilityTier.javaStdlib);
      expect(report.prefersNativeRhino, isTrue);
      expect(report.matchedFeatures, containsAll(['javax.crypto', 'java.math.BigInteger']));
    });

    test('classifies full reflection / Synchronizer / X5 rules', () {
      final report = RuleCapabilityClassifier.classify(
        'var fn = new Packages.org.mozilla.javascript.Synchronizer(work);'
        'fba.open("x5_webview_single://https://example.com");',
      );
      expect(report.tier, RuleCapabilityTier.javaReflectFull);
      expect(report.needsX5WebView, isTrue);
      expect(report.matchedFeatures, containsAll(['Synchronizer', 'x5_webview']));
    });
  });

  group('NativeJavaHost rhino_eval', () {
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeJavaHost.channel, null);
    });

    test('dispatches capabilities and rhino_eval via deepcloud/native_java on Android', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeJavaHost.channel, (call) async {
        if (call.method == 'invoke') {
          final args = call.arguments as Map;
          final req = args['request'] as Map;
          if (req['op'] == 'capabilities') {
            return {
              'ok': true,
              'value': {'nativeJavaEnhancement': true, 'rhinoEnhancement': true},
            };
          }
          if (req['op'] == 'rhino_eval') {
            return {'ok': true, 'value': 'eval:${req['script']}:${req['args']?['k']}'};
          }
        }
        return null;
      });

      final caps = await NativeJavaHost.invoke(
        {'op': 'capabilities'},
        session: 's1',
        filesDirectory: '/tmp/root',
        androidForTesting: true,
        enhanced: true,
      );
      expect(caps['ok'], isTrue);
      expect(caps['value']['rhinoEnhancement'], isTrue);

      final res = await NativeJavaHost.invoke(
        {'op': 'rhino_eval', 'script': 'k + "_ok"', 'args': {'k': 'val'}},
        session: 's1',
        filesDirectory: '/tmp/root',
        androidForTesting: true,
        enhanced: true,
      );
      expect(res['ok'], isTrue);
      expect(res['value'], 'eval:k + "_ok":val');
    });
  });
}
