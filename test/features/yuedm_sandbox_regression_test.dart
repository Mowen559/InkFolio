import 'dart:convert';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_storage_bridge.dart';
import 'package:deepcloud_mobile/core/router/action/action_search_rules_resolver.dart';
import 'package:deepcloud_mobile/core/router/action_dialog_helper.dart';
import 'package:deepcloud_mobile/core/router/action_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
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

  test('\$.require preserves constructor invocation (new mod.Ctor) for ResExtraInputBox mode switch', () async {
    const libSource = r'''
      const LinearLayout = android.widget.LinearLayout;
      const LayoutInflater = android.view.LayoutInflater;
      const TextView = android.widget.TextView;
      const View = android.view.View;
      const R = com.example.hikerview.R;
      const CustomBottom = com.example.hikerview.ui.view.CustomBottomRecyclerViewPopup;
      const XPopup = com.lxj.xpopup.XPopup;

      function ExtraBox(opts) {
        this.create = function(parentView) {
          const item = LayoutInflater.from(null).inflate(R.layout.item_input, parentView, false);
          const btn = item.findViewById(R.id.search);
          btn.setText(opts.title || '');
          btn.setVisibility(0);
          btn.setOnClickListener(new View.OnClickListener({
            onClick() { opts.click && opts.click(); }
          }));
          return item;
        };
      }

      function showWithExtra(cfg) {
        const extra = new ExtraBox({ title: cfg.extraTitle, click: cfg.extraClick });
        const listener = new CustomBottom.ClickListener({
          click(val, idx) { cfg.click && cfg.click(val, idx); },
          onLongClick() {}
        });
        const custom = new CustomBottom(null)
          .withTitle(cfg.title)
          .with(cfg.options, 3, listener)
          .withOnCreateCallback(function(base) {
            if (!cfg.extraTitle) return;
            const rv = base.findViewById(R.id.recyclerView);
            const linear = rv.getParent();
            const inputItem = extra.create(linear);
            linear.addView(inputItem, 1);
          });
        new XPopup.Builder(null).asCustom(custom).show();
      }

      $.exports = { ExtraBox: ExtraBox, showWithExtra: showWithExtra };
    ''';

    final rule = HikerRule(
      id: 'ctor_export_test',
      title: 'ModeCtorTest',
      url: 'hiker://empty',
      colType: 'text_1',
      pages: jsonEncode([
        {'path': 'popLib.js', 'name': 'popLib.js', 'rule': libSource},
      ]),
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: rule.url, page: 1);

    await engine.executeCode('''js:
      const popLib = \$.require('hiker://page/popLib.js?rule=ModeCtorTest');
      const boxCheck = new popLib.ExtraBox({ title: 'probe' });
      if (typeof boxCheck.create !== 'function') {
        throw new Error('constructor this lost: create=' + typeof boxCheck.create);
      }
      globalThis.__switchedMode = '';
      popLib.showWithExtra({
        title: '当前：站点A',
        options: ['站点A', '站点B'],
        extraTitle: '动漫',
        extraClick: function() {
          popLib.showWithExtra({
            title: '切换分组 · 动漫',
            options: ['动漫', '⇄ 切漫画'],
            extraTitle: '',
            click: function(v) {
              if (v === '⇄ 切漫画') {
                globalThis.__switchedMode = '漫画';
                globalThis.__modeSwitchReturn = 'hiker://empty';
                return 'hiker://empty';
              }
            }
          });
        }
      });
    ''', fromAction: true);

    expect(engine.collectedUiActions, hasLength(1));
    final firstAction = engine.collectedUiActions.first;
    expect(firstAction.action, 'showSelectOptions');
    expect(firstAction.payload['extraButtonTitle'], '动漫');

    final step1Js = ActionDialogHelper.buildSelectCallbackScript(
      firstAction.payload['js'] as String,
      const HikerSelectResult(value: '', index: -2),
    );
    await engine.executeCode('js:$step1Js', fromAction: true);

    expect(engine.collectedUiActions, hasLength(1));
    final secondAction = engine.collectedUiActions.first;
    expect(secondAction.payload['title'], '切换分组 · 动漫');

    final step2Js = ActionDialogHelper.buildSelectCallbackScript(
      secondAction.payload['js'] as String,
      const HikerSelectResult(value: '⇄ 切漫画', index: 1),
    );
    await engine.executeCode('js:$step2Js', fromAction: true);
    expect(await engine.evaluateRaw('globalThis.__switchedMode'), '漫画');
    expect(await engine.evaluateRaw('globalThis.__modeSwitchReturn'), 'hiker://empty');

    await engine.close();
  });

  test('MY_URL assignment is not shadowed and pd resolves relative hrefs via MY_URL or last fetched HTTP url', () async {
    final ruleA = HikerRule(
      id: 'rel_url_myurl',
      title: 'RelUrlMyUrl',
      url: 'hiker://empty##https://dm84.tv/show-1------1.html',
      colType: 'text_1',
    );
    final engineA = HikerJsEngine(rule: ruleA);
    await engineA.initSandbox(currentUrl: ruleA.url, page: 1);
    final itemsA = await engineA.executeCode('''js:
      MY_URL = MY_URL.replace('hiker://empty##', '');
      var resolved = pd('<div class="item"><a href="/v/5502.html">EP</a></div>', 'a&&href');
      setResult([{ title: MY_URL, url: resolved + '#immersiveTheme#' }]);
    ''');
    expect(itemsA, hasLength(1));
    expect(itemsA.first.title, 'https://dm84.tv/show-1------1.html');
    expect(itemsA.first.url, 'https://dm84.tv/v/5502.html#immersiveTheme#');
    await engineA.close();

    final ruleB = HikerRule(
      id: 'rel_url_agg',
      title: 'RelUrlAgg',
      url: 'hiker://empty',
      colType: 'text_1',
    );
    final engineB = HikerJsEngine(rule: ruleB);
    await engineB.initSandbox(currentUrl: ruleB.url, page: 1);
    final itemsB = await engineB.executeCode('''js:
      globalThis.__preloadedUrl = 'https://dm84.tv/show-1------1.html';
      globalThis.html = '<a href="/v/5502.html">EP</a>';
      var body = request('https://dm84.tv/show-1------1.html');
      setResult([{ title: 'item', url: pd(body, 'a&&href') }]);
    ''');
    expect(itemsB, hasLength(1));
    expect(itemsB.first.url, 'https://dm84.tv/v/5502.html');
    await engineB.close();
  });

  test('getResCode, MY_RULE.pages->pageList sync, cross-rule putVar/getVar, and hiker://search extra.rules work in QuickJS', () async {
    final outerRule = HikerRule(
      id: 'search_agg_test',
      title: 'AggHost',
      url: 'hiker://empty##fypage',
      searchUrl: 'hiker://empty?keyword=**',
      colType: 'text_1',
      pages: jsonEncode([
        {'path': 'subList', 'name': 'subList', 'rule': 'js:return JSON.stringify([{title:"SubA", url:"hiker://empty##https://dm84.tv/show-1------fypage.html", search_url:"/s-**---------fypage.html", searchFind:"js:var h=getResCode();setResult([{title:h,url:MY_HOME}]);", pages:JSON.stringify([{path:"erji",name:"erji",rule:"js:setResult([])"}])}]);'}
      ]),
    );

    final engine = HikerJsEngine(rule: outerRule);
    await engine.initSandbox(currentUrl: 'hiker://empty?keyword=斗罗', page: 1, keyword: '斗罗', myType: 'search');
    final items = await engine.executeCode('''js:
      var requestedUrls = [];
      var _origFetch = fetch;
      globalThis.request = globalThis.fetch = function(u, opt) {
        if (String(u).indexOf('https://') === 0) {
          requestedUrls.push(u);
          return 'HTML:' + u;
        }
        return _origFetch(u, opt);
      };
      MY_RULE.title = 'SubA';
      MY_RULE.url = 'hiker://empty##https://dm84.tv/show-1------fypage.html';
      MY_RULE.pages = JSON.stringify([{ path: 'erji', name: 'erji', rule: 'js:1' }]);
      MY_URL = '/s-' + getParam('keyword') + '---------fypage.html';
      var body = getResCode();
      var erjiMatch = (MY_RULE.pageList || []).find(function(v) { return v.path === 'erji'; });
      putVar('sharedGate_1', 'ready');
      MY_RULE.title = 'SubB';
      var gateSeen = getVar('sharedGate_1', '');
      setResult([{ title: body + '|' + MY_HOME + '|' + (erjiMatch ? erjiMatch.path : 'none') + '|' + gateSeen, url: requestedUrls[0] || '' }]);
    ''');
    expect(items, hasLength(1));
    expect(items.first.title, 'HTML:https://dm84.tv/s-斗罗---------1.html|https://dm84.tv|erji|ready');
    await engine.close();

    final resolved = await ActionSearchRulesResolver.resolve(
      nav: HikerNavigation(kind: HikerNavKind.search, url: 'hiker://search?s=斗罗', keyword: '斗罗'),
      item: RuleItem(
        title: '点我开始聚合搜索',
        url: 'hiker://search?s=斗罗',
        extra: {
          'rules': r'() => JSON.stringify([{ title: "动漫巴士", url: "https://dm84.tv", search_url: "/s-**---------fypage.html", searchFind: "js:setResult([])" }])',
        },
      ),
      currentRule: outerRule,
    );
    expect(resolved.customRules, isNotNull);
    expect(resolved.customRules, hasLength(1));
    expect(resolved.customRules!.first.title, '动漫巴士');
    expect(resolved.customRules!.first.searchUrl, '/s-**---------fypage.html');
  });
}
