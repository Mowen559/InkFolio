import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/hiker_java_settings.dart';
import 'package:deepcloud_mobile/core/config/hiker_java_policy.dart';
import 'package:deepcloud_mobile/core/engine/bridge/pc_jvm_reflect_bridge.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/engine/isolate/isolate_warm_pool.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/sync/sync_storage_filter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDownAll(PcJvmReflectBridge.dispose);

  test('default false, persistent preference and page snapshots are independent', () async {
    String? persisted;
    HikerJavaPolicy.debugReader = () async => persisted;
    HikerJavaPolicy.debugWriter = (value) async { persisted = value; };
    final oldPage = HikerRule(id: 'old', title: 'old', url: 'hiker://empty');
    expect(await HikerJavaPolicy.capture(oldPage), false);
    await HikerJavaPolicy.save(true);
    expect(persisted, 'true');
    expect(await HikerJavaPolicy.capture(oldPage.copyWith()), false);
    final newPage = HikerRule(id: 'new', title: 'new', url: 'hiker://empty');
    expect(await HikerJavaPolicy.capture(newPage), true);
    await HikerJavaPolicy.save(false);
    expect(await HikerJavaPolicy.capture(newPage), true);
    expect(newPage.toMap().containsKey('nativeJavaCompatibility'), false);
    expect(SyncStorageFilter.isLocalOnlyStorageKey(HikerJavaPolicy.key), true);
    expect(SyncStorageFilter.isLocalOnlyStorageKey(HikerJavaPolicy.rhinoModeKey), true);
    expect(SyncStorageFilter.isLocalOnlyStorageKey('${HikerJavaPolicy.ruleRhinoModePrefix}demo'), true);
    HikerJavaPolicy.debugReader = null;
    HikerJavaPolicy.debugWriter = null;
  });

  test('real QuickJS bundle exposes opt-in native API without replacing mapped classes', () async {
    final engine = HikerJsEngine(
      rule: HikerRule(id: 'native-js', title: 'native-js', url: 'hiker://empty'),
      javaRpcHandler: (payload) => payload['op'] == 'capabilities'
          ? {'ok': true, 'value': {'nativeJavaEnhancement': true, 'nativeJvm': true}}
          : {'ok': true, 'value': {'__javaRef': 1, '__javaSession': 'fixture', 'kind': 'class', 'name': payload['name']}},
    );
    addTearDown(engine.close);
    await engine.initSandbox(currentUrl: 'hiker://empty', initialVariables: const {}, prefetchUrl: false);
    final result = engine.jsRuntime.evaluate("findNativeJavaClass('java.lang.String') !== java.lang.String");
    expect(result.isError, false, reason: result.stringResult);
    expect(result.stringResult, 'true');
  });

  testWidgets('compatibility switch persists preference independently of host readiness', (tester) async {
    String? saved;
    HikerJavaPolicy.debugWriter = (value) async { saved = value; };
    await HikerJavaPolicy.save(false);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HikerJavaSettings(probe: () async => false))));
    await tester.pumpAndSettle();
    expect(find.text('原生 Java 兼容增强'), findsOneWidget);
    expect(find.textContaining('宿主未就绪'), findsOneWidget);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(saved, 'true');
    expect(HikerJavaPolicy.enabled, true);
    await HikerJavaPolicy.save(false);
    HikerJavaPolicy.debugWriter = null;
  });

  testWidgets('Android Rhino 3-mode radio options persist disableRhino and forceRhino', (tester) async {
    final kv = <String, String>{};
    HikerJavaPolicy.resetRhinoStateForTesting();
    HikerJavaPolicy.debugKvReader = (k) async => kv[k];
    HikerJavaPolicy.debugKvWriter = (k, v) async { kv[k] = v; };
    HikerJavaPolicy.debugWriter = (_) async {};
    addTearDown(() {
      HikerJavaPolicy.resetRhinoStateForTesting();
      HikerJavaPolicy.debugKvReader = null;
      HikerJavaPolicy.debugKvWriter = null;
      HikerJavaPolicy.debugWriter = null;
    });

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: HikerJavaSettings(
          key: const ValueKey('rhino_3mode_settings'),
          probe: () async => true,
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(find.text('智能按需'), findsOneWidget);
    expect(find.text('纯 QuickJS 垫片（默认）'), findsOneWidget);
    expect(find.text('宿主可用'), findsOneWidget);

    expect(HikerJavaPolicy.rhinoMode, HikerAndroidRhinoMode.disableRhino);
    await tester.tap(find.text('智能按需'));
    await tester.pumpAndSettle();
    expect(HikerJavaPolicy.rhinoMode, HikerAndroidRhinoMode.auto);
    expect(kv[HikerJavaPolicy.rhinoModeKey], 'auto');

    await tester.tap(find.text('纯 QuickJS 垫片（默认）'));
    await tester.pumpAndSettle();
    expect(HikerJavaPolicy.rhinoMode, HikerAndroidRhinoMode.disableRhino);
    expect(kv[HikerJavaPolicy.rhinoModeKey], 'disableRhino');

    await tester.tap(find.text('强制原生 Rhino'));
    await tester.pumpAndSettle();
    expect(HikerJavaPolicy.rhinoMode, HikerAndroidRhinoMode.forceRhino);
    expect(kv[HikerJavaPolicy.rhinoModeKey], 'forceRhino');
  });

  test('Flutter PC bridge runs enhanced varargs while legacy still fails to match', () async {
    if (!PcJvmReflectBridge.isDesktopSupported) return;
    for (final enhanced in [false, true]) {
      final session = 'flutter-enhanced-$enhanced';
      final caps = await PcJvmReflectBridge.invoke({'op': 'capabilities'}, session: session, enhanced: enhanced);
      expect(caps['ok'], true, reason: '${caps['error']}');
      expect(caps['value']['nativeJavaEnhancement'], enhanced);
      final loaded = await PcJvmReflectBridge.invoke({'op': 'load', 'name': 'java.lang.String'}, session: session, enhanced: enhanced);
      final call = await PcJvmReflectBridge.invoke({
        'op': 'call', 'handle': loaded['value']['__javaRef'], 'name': 'format', 'args': ['%s-%s', 'a', 'b'],
      }, session: session, enhanced: enhanced);
      expect(call['ok'], enhanced);
      if (enhanced) expect(call['value'], 'a-b');
      await PcJvmReflectBridge.close(session);
    }
  });

  test('real worker warm reuse keeps enhanced Java sessions connected and isolates modes', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    HikerJavaPolicy.debugWriter = (_) async {};
    await HikerJavaPolicy.save(true);
    final page = HikerRule(id: 'warm-native', title: 'warm-native', url: 'hiker://empty');
    Future<String> probe(HikerRule rule, bool enhanced) async {
      final worker = HikerIsolateRunner.acquire(rule: rule);
      try {
        await worker.initSandbox(currentUrl: rule.url, prefetchUrl: false, initialVariablesOverride: const {});
        final rows = await worker.executeCode(enhanced
            ? "setResult([{title:findNativeJavaClass('java.lang.String').format('%s-%s','a','b')}]);"
            : "setResult([{title:String(getRuntimeCapabilities().java.nativeJavaEnhancement)}]);");
        return rows.single.title;
      } finally { worker.recycleOrDispose(); }
    }
    try {
      expect(await probe(page, true), 'a-b');
      expect(await probe(page.copyWith(), true), 'a-b');
      await HikerJavaPolicy.save(false);
      expect(await probe(page.copyWith(), true), 'a-b');
      expect(await probe(HikerRule(id: page.id, title: page.title, url: page.url), false), 'false');
    } finally {
      HikerIsolateWarmPool.instance.clear();
      await HikerJavaPolicy.save(false);
      HikerJavaPolicy.debugWriter = null;
    }
  });
}
