import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/sandbox_ui_actions_script.dart';
import 'package:deepcloud_mobile/core/engine/shims/dom_and_media_shim.dart';

Map<String, dynamic> _loadContractFixture() {
  final candidates = [
    '../docs/contracts/fixtures/hiker-find-item-contract.json',
    'docs/contracts/fixtures/hiker-find-item-contract.json',
  ];
  for (final p in candidates) {
    final file = File(p);
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
  }
  throw StateError('Missing shared contract fixture: hiker-find-item-contract.json');
}

void main() {
  group('Dual-platform findItem / findItemsByCls behavioral contract (QuickJS)', () {
    late JavascriptRuntime jsRuntime;
    late Map<String, dynamic> fixture;

    setUpAll(() {
      fixture = _loadContractFixture();
    });

    setUp(() {
      jsRuntime = getJavascriptRuntime(xhr: false);
      jsRuntime.evaluate('''
        var global = globalThis;
        var window = globalThis;
        var sendMessage = function() { return ""; };
        global.d = [];
        global.MY_PARAMS = {};
      ''');
      final uiRet = jsRuntime.evaluate('(function(global) {\n${SandboxUiActionsScript.build()}\n})(globalThis);');
      expect(uiRet.isError, isFalse, reason: uiRet.stringResult);
      final shimRet = jsRuntime.evaluate('(function(global) {\n${HikerDomAndMediaShim.build()}\n})(globalThis);');
      expect(shimRet.isError, isFalse, reason: shimRet.stringResult);
    });

    tearDown(() {
      try {
        jsRuntime.dispose();
      } catch (_) {}
    });

    test('matches shared contract cases identically to Electron Node vm', () {
      final itemsJson = jsonEncode(fixture['items']);
      final clickedJson = jsonEncode(fixture['clickedItem']);
      final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();

      for (final c in cases) {
        final useClicked = c['useClickedItem'] == true;
        final queryJson = jsonEncode(c['query']);
        final res = jsRuntime.evaluate('''
          (function() {
            global.d = [];
            global.__HK_ITEMS__ = $itemsJson;
            global.MY_PARAMS = ${useClicked ? '{ __clickedItem: $clickedJson }' : '{}'};
            var hit = findItem($queryJson);
            return JSON.stringify({
              title: hit.title,
              aid: hit.extra ? hit.extra.aid : null,
              bvid: hit.extra ? hit.extra.bvid : null,
              extraIsObj: !!(hit && hit.extra && typeof hit.extra === 'object')
            });
          })();
        ''');
        expect(res.isError, isFalse, reason: '${c['name']}: ${res.stringResult}');
        final parsed = jsonDecode(res.stringResult) as Map<String, dynamic>;
        expect(parsed['title'], c['expectTitle'], reason: 'case ${c['name']} title');
        if (c['expectAid'] != null) {
          expect(parsed['aid'], c['expectAid'], reason: 'case ${c['name']} aid');
        }
        if (c['expectBvid'] != null) {
          expect(parsed['bvid'], c['expectBvid'], reason: 'case ${c['name']} bvid');
        }
        if (c['expectExtraObject'] == true) {
          expect(parsed['extraIsObj'], isTrue, reason: 'case ${c['name']} extra object');
        }
      }

      final clsCase = fixture['clsCase'] as Map<String, dynamic>;
      final clsRes = jsRuntime.evaluate('''
        (function() {
          global.d = [];
          global.__HK_ITEMS__ = $itemsJson;
          var list = findItemsByCls(${jsonEncode(clsCase['query'])});
          return JSON.stringify({
            count: list.length,
            titles: list.map(function(it) { return it.title; })
          });
        })();
      ''');
      expect(clsRes.isError, isFalse, reason: clsRes.stringResult);
      final clsParsed = jsonDecode(clsRes.stringResult) as Map<String, dynamic>;
      expect(clsParsed['count'], clsCase['expectCount']);
      expect(clsParsed['titles'], clsCase['expectTitles']);
    });
  });
}
