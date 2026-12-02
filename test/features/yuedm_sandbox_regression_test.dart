import 'dart:convert';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_storage_bridge.dart';
import 'package:deepcloud_mobile/core/router/action_dialog_helper.dart';
import 'package:deepcloud_mobile/core/router/action_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    HikerStorageBridge.clearMemoryCache();
  });

  test('Non-warm re-init on same HikerJsEngine preserves JSON.parse, Function, safeSendMessage and setResult', () async {
    final rule = HikerRule(
      id: 'reinit_test',
      title: 'ReinitTest',
      url: 'hiker://empty',
      colType: 'text_1',
      pages: jsonEncode([
        {'path': 'modA', 'name': 'modA', 'rule': r'$.exports = { ok: true };'}
      ]),
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: rule.url, page: 1);
    await engine.initSandbox(currentUrl: rule.url, page: 1, warmReuse: false);

    final items = await engine.executeCode('''js:
      const mod = \$.require('hiker://page/modA?rule=ReinitTest');
      const parsed = JSON.parse('{"n":42}');
      setResult([{ title: mod.ok + ':' + parsed.n, url: 'hiker://empty', col_type: 'text_1' }]);
    ''');
    expect(items, hasLength(1));
    expect(items.first.title, 'true:42');
    await engine.close();
  });

  test('method_setResult, method_addItemAfter and method_addItemBefore do not recurse when globals are hijacked', () async {
    final rule = HikerRule(
      id: 'hijack_guard_test',
      title: 'HijackGuard',
      url: 'hiker://empty',
      colType: 'text_1',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: rule.url, page: 1);

    final items = await engine.executeCode('''js:
      var collector = [];
      setResult = function(param0, p1, p2, p3) {
        Array.prototype.push.apply(collector, param0);
        method_setResult.invoke(javaContext, collector, CALLBACK_KEY, MY_RULE, MY_TYPE);
      };
      addItemAfter = function(anchor, payload) {
        method_addItemAfter.invoke(javaContext, anchor, payload);
      };
      addItemBefore = function(anchor, payload) {
        method_addItemBefore.invoke(javaContext, anchor, payload);
      };
      setResult([{ title: 'A', url: 'hiker://empty', extra: { id: 'a1' } }]);
      addItemAfter('a1', { title: 'B', url: 'hiker://empty' });
      addItemBefore('a1', { title: 'Z', url: 'hiker://empty' });
    ''');
    expect(items.map((e) => e.title).toList(), ['Z', 'A', 'B']);
    expect(engine.collectedUiActions.map((a) => a.action).toList(), ['addItemAfter', 'addItemBefore']);
    await engine.close();
  });

  test('rsaEncrypt delegates to native Dart RSA even after HikerCoreShim attach', () async {
    final rule = HikerRule(
      id: 'rsa_parity_test',
      title: 'RsaParity',
      url: 'hiker://empty',
      colType: 'text_1',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: rule.url, page: 1);

    const pubKey = 'MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAqVC5iaVc/IX9NVB2uLeyXT19pJiSFDXEmBauh5Sx1KpFQQmkEhw7XQpJSMjMLnS8Do3s203LYiwZfT65Au4R70AnKzNIEoJmJYmt9+i29iZ67Sk4CFNb5aVskRBPXzgtqGQQtm8uUhh5OShjbZF7wD+WHOIV8iT7ILGol0YWQTWse5VHfDy614jEk6b8qIy6SP13WWOPObiuraQukeUr1eUb3kyhHgK2skfXuuSfz5LVR/0PKFRJecOu/JhZY+FjmYIiJSA1wbYROZBJhQ15Amp/JY7z1eI+usTYH6q1jVY3BcrM9rN3qKeSEOhrCP5llREZLiZ9QDVyQqZwKTKk4wIDAQAB';
    final cipher = await engine.evaluateRaw(
      "rsaEncrypt('test-payload', '$pubKey', { config: 'RSA/ECB/PKCS1Padding', type: 1, long: 2, block: true })",
    );
    expect(cipher, isNotNull);
    expect(cipher!.length, greaterThan(100));
    await engine.close();
  });

  test('fetch("hiker://page/...") strips leading js: and normalizes const/let without mutating pageList', () async {
    final rule = HikerRule(
      id: 'page_eval_norm',
      title: 'PageEvalNorm',
      url: 'hiker://empty',
      colType: 'text_1',
      pages: jsonEncode([
        {
          'path': 'frameLoad',
          'name': 'frameLoad',
          'rule': "js:\n/* header comment */\nconst valA = 'ok';\nlet valB = 2;\nsetResult([{ title: valA + '_' + valB, url: 'hiker://empty' }]);",
        }
      ]),
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: rule.url, page: 1);

    final items = await engine.executeCode('''js:
      const pageRaw = JSON.parse(fetch('hiker://page/frameLoad?rule=PageEvalNorm')).rule;
      eval(pageRaw);
    ''');
    expect(items, hasLength(1));
    expect(items.first.title, 'ok_2');

    final preservedPrefix = await engine.evaluateRaw("MY_RULE.pageList[0].rule.indexOf('js:') === 0");
    expect(preservedPrefix, 'true');
    await engine.close();
  });

  test('Collection sub-site variables written under hijacked MY_RULE.title persist across engines', () async {
    final persisted = <String, String>{};
    Future<void> persistVar(String k, String? v) async {
      if (v == null || v.isEmpty) {
        persisted.remove(k);
      } else {
        persisted[k] = v;
      }
    }

    final rule = HikerRule(
      id: 'col_vars_test',
      title: 'OuterCol',
      url: 'hiker://empty',
      colType: 'text_1',
    );

    final detailEngine = HikerJsEngine(rule: rule, persistVariable: persistVar);
    await detailEngine.initSandbox(currentUrl: rule.url, page: 1);
    await detailEngine.executeCode('''js:
      MY_RULE.title = 'SubSiteAlpha';
      putMyVar('sessiontoken', 'tok_sub_999');
      setResult([{ title: 'detail', url: 'hiker://empty' }]);
    ''');
    await detailEngine.close();

    expect(persisted['SubSiteAlpha@sessiontoken'], 'tok_sub_999');
    expect(persisted.containsKey('__subrules__:OuterCol'), isTrue);

    // Simulate cold engine reload inheriting only scopedSnapshot('OuterCol')
    HikerStorageBridge.clearMemoryCache();
    final scoped = Map<String, String>.from(persisted);
    final epEngine = HikerJsEngine(rule: rule, persistVariable: persistVar);
    await epEngine.initSandbox(currentUrl: rule.url, page: 1, initialVariables: scoped);
    final epItems = await epEngine.executeCode('''js:
      MY_RULE.title = 'SubSiteAlpha';
      setResult([{ title: getMyVar('sessiontoken', ''), url: 'hiker://empty' }]);
    ''');
    expect(epItems, hasLength(1));
    expect(epItems.first.title, 'tok_sub_999');
    await epEngine.close();
  });

  test('buildSelectCallbackScript runs return __xpopupInvoke, statements, expressions and function literals cleanly', () async {
    final rule = HikerRule(
      id: 'select_cb_test',
      title: 'SelectCbTest',
      url: 'hiker://empty',
      colType: 'text_1',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: rule.url, page: 1);

    await engine.executeCode('''js:
      globalThis.__xpopupInvoke = function(id, idx, val) {
        return 'toast://' + id + ':' + idx + ':' + val;
      };
    ''');

    final invokeScript = ActionDialogHelper.buildSelectCallbackScript(
      'return globalThis.__xpopupInvoke("xp_99", MY_INDEX, input);',
      const HikerSelectResult(value: '次元城APP', index: 2),
    );
    final invokeItems = await engine.executeCode('js:$invokeScript', fromAction: true);
    expect(invokeItems, hasLength(1));
    expect(invokeItems.first.title, 'toast://xp_99:2:次元城APP');

    final exprScript = ActionDialogHelper.buildSelectCallbackScript(
      '"toast://" + input + "#" + MY_INDEX',
      const HikerSelectResult(value: '源B', index: 1),
    );
    final exprItems = await engine.executeCode('js:$exprScript', fromAction: true);
    expect(exprItems.first.title, 'toast://源B#1');

    final fnScript = ActionDialogHelper.buildSelectCallbackScript(
      '(v, i) => "toast://" + v + "@" + i',
      const HikerSelectResult(value: '源C', index: 3),
    );
    final fnItems = await engine.executeCode('js:$fnScript', fromAction: true);
    expect(fnItems.first.title, 'toast://源C@3');

    await engine.close();
  });

  test('Warm sandbox reuse restores mutated MY_RULE.title and hijacked setResult back to outer rule', () async {
    final persisted = <String, String>{};
    Future<void> persistVar(String k, String? v) async {
      if (v == null || v.isEmpty) {
        persisted.remove(k);
      } else {
        persisted[k] = v;
      }
    }

    final rule = HikerRule(
      id: 'warm_reset_rule',
      title: 'OuterAggregator',
      url: 'hiker://empty',
      colType: 'text_1',
    );
    final engine = HikerJsEngine(rule: rule, persistVariable: persistVar);
    await engine.initSandbox(currentUrl: rule.url, page: 1);
    await engine.executeCode('''js:
      MY_RULE.title = 'HijackedSubSite';
      var _orig = setResult;
      setResult = function(list) {
        _orig([{ title: 'POISONED:' + list[0].title, url: 'hiker://empty' }]);
      };
      setResult([{ title: 'inner', url: 'hiker://empty' }]);
    ''');

    // Warm reuse reset must restore MY_RULE.title & clean setResult
    await engine.initSandbox(currentUrl: rule.url, page: 1, warmReuse: true);
    final cleanItems = await engine.executeCode('''js:
      putMyVar('curSite', '5');
      setResult([{ title: MY_RULE.title + ':' + getMyVar('curSite', ''), url: 'hiker://empty' }]);
    ''');
    expect(cleanItems, hasLength(1));
    expect(cleanItems.first.title, 'OuterAggregator:5');
    expect(persisted['OuterAggregator@curSite'], '5');
    expect(persisted.containsKey('HijackedSubSite@curSite'), isFalse);

    await engine.close();
  });
}
