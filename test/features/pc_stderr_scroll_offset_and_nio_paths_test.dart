import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/engine/isolate/isolate_assets_and_storage.dart';
import 'package:deepcloud_mobile/core/engine/isolate/isolate_warm_pool.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_storage_bridge.dart';
import 'package:deepcloud_mobile/core/engine/shims/java_io_file_shim_script.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_sliver_builder.dart';

class _ThresholdSwitchHarness extends StatefulWidget {
  final ScrollController controller;
  final List<RuleItem> initialItems;

  const _ThresholdSwitchHarness({
    super.key,
    required this.controller,
    required this.initialItems,
  });

  @override
  State<_ThresholdSwitchHarness> createState() => _ThresholdSwitchHarnessState();
}

class _ThresholdSwitchHarnessState extends State<_ThresholdSwitchHarness> {
  late List<RuleItem> _items = widget.initialItems;

  void updateItems(List<RuleItem> next) => setState(() => _items = next);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: ColTypeSliverBuilder.buildPortalScrollView(
          scrollKey: const PageStorageKey<String>('frame_session_1'),
          controller: widget.controller,
          horizontalPadding: 16,
          verticalPadding: 8,
          maxWidth: 1180,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          items: _items,
          onItemTap: (_) {},
        ),
      ),
    );
  }
}

void main() {
  testWidgets('Crossing virtualizeThreshold=48 does not resurrect stale PageStorage offset', (tester) async {
    tester.view.physicalSize = const Size(1280, 670);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    final key = GlobalKey<_ThresholdSwitchHarnessState>();

    List<RuleItem> makeEpisodes(int count) => [
          for (int i = 1; i <= count; i++)
            RuleItem(title: '1-$i', url: 'https://example.com/$i', colType: ArticleColType.text5),
        ];

    await tester.pumpWidget(_ThresholdSwitchHarness(
      key: key,
      controller: ctrl,
      initialItems: makeEpisodes(200),
    ));
    await tester.pumpAndSettle();

    ctrl.jumpTo(220);
    await tester.pumpAndSettle();
    expect(ctrl.offset, 220.0);

    // Switch to <= 48 items (SingleChildScrollView) and verify top offset
    key.currentState!.updateItems(makeEpisodes(12));
    await tester.pumpAndSettle();
    expect(ctrl.offset, 0.0);

    // Switch back to > 48 items (CustomScrollView): must NOT resurrect 220.0
    key.currentState!.updateItems(makeEpisodes(160));
    await tester.pumpAndSettle();
    expect(ctrl.offset, 0.0);
  });

  test('HikerJavaIoFileShimScript provides java.nio.file.Paths.get().normalize()', () {
    final runtime = getJavascriptRuntime();
    addTearDown(runtime.dispose);

    runtime.evaluate('var global = globalThis; global.java = global.java || {};');
    runtime.evaluate(HikerJavaIoFileShimScript.build());
    final res = runtime.evaluate(
      "java.nio.file.Paths.get('https://gitee.com/repo/juyue', '../global/js/x5ui.js').normalize().toString()",
    );
    expect(res.stringResult, 'https://gitee.com/repo/global/js/x5ui.js');
  });

  test('Engine HTTP and network bridge do not write directly to dart:io stderr', () {
    final httpSrc = File('lib/core/engine/hiker_http_executor.dart').readAsStringSync();
    final netSrc = File('lib/core/engine/hiker_network_bridge.dart').readAsStringSync();
    expect(httpSrc.contains('stderr.write'), isFalse);
    expect(netSrc.contains('stderr.write'), isFalse);
  });

  test('Rule-scoped variables do not leak bare keys across rules in memory or SQLite', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    HikerStorageBridge.clearMemoryCache();
    addTearDown(() async {
      await AppDatabase.instance.clearVar('RuleA@host');
      await AppDatabase.instance.clearVar('RuleA@cfg_loaded');
      await AppDatabase.instance.clearVar('cfg_loaded');
      await AppDatabase.instance.clearVar('host');
      HikerStorageBridge.clearMemoryCache();
    });

    await IsolateAssetsAndStorage.enqueueVarWrite('RuleA@host', 'https://other.example', 'RuleA');
    await IsolateAssetsAndStorage.enqueueVarWrite('cfg_loaded', '1', 'RuleA');
    await IsolateAssetsAndStorage.drainStorageWrites();

    // Simulate legacy DB pollution where bare 'host' coexists with 'RuleA@host'
    await AppDatabase.instance.putVar('host', 'https://other.example');

    final minoMem = HikerStorageBridge.scopedSnapshot('RuleB');
    expect(minoMem.containsKey('host'), isFalse);
    expect(minoMem.containsKey('cfg_loaded'), isFalse);
    expect(HikerStorageBridge.getMyVar('host', '', 'RuleB'), '');

    final minoDb = await AppDatabase.instance.getScopedVars('RuleB');
    expect(minoDb.containsKey('host'), isFalse);
    expect(minoDb.containsKey('cfg_loaded'), isFalse);
  });

  test('Warm-reused isolate preserves storage0.putMyVar written in previous execution', () async {
    HikerStorageBridge.clearMemoryCache();
    HikerIsolateWarmPool.instance.clear();
    final rule = HikerRule(id: 'warm_var_test', title: 'WarmVarRule', url: 'hiker://empty');

    final r1 = HikerIsolateRunner.acquire(rule: rule);
    await r1.initSandbox(currentUrl: 'hiker://empty', page: 1);
    await r1.executeCode('js:storage0.putMyVar("ep_lists", [["01\$a"], ["02\$b"]]); setResult([]);');
    r1.recycleOrDispose();

    final r2 = HikerIsolateRunner.acquire(rule: rule);
    await r2.initSandbox(currentUrl: 'hiker://empty', page: 1, myType: 'action');
    final res = await r2.executeCode(
      'js:var l = storage0.getMyVar("ep_lists") || []; setResult([{ title: "len=" + l.length }]);',
      fromAction: true,
    );
    r2.recycleOrDispose();
    expect(res.single.title, 'len=2');
  });
}
