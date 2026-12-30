import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_shim_bridge.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/sandbox_runtime_shims.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/sandbox_ui_actions_script.dart';

String _resolveAsset(String rel) {
  for (final p in [rel, '../deepcloud-client/$rel']) {
    final f = File(p);
    if (f.existsSync()) return f.readAsStringSync();
  }
  throw StateError('Missing test asset: $rel');
}

void main() {
  group('QuickJS JavaAdapter & selectBottomResIcon contract (#577)', () {
    late JavascriptRuntime jsRuntime;
    late List<Map<String, dynamic>> uiActions;

    setUp(() async {
      jsRuntime = getJavascriptRuntime(xhr: false);
      uiActions = [];

      jsRuntime.evaluate('''
        var global = globalThis;
        var window = globalThis;
        global.__uiActions = [];
      ''');
      jsRuntime.onMessage('__native_uiAction', (dynamic args) {
        if (args is Map<String, dynamic>) {
          uiActions.add(args);
        } else if (args is String) {
          uiActions.add(jsonDecode(args) as Map<String, dynamic>);
        }
        return '';
      });
      jsRuntime.onMessage('__native_log', (_) => '');
      jsRuntime.onMessage('__native_toast', (_) => '');
      jsRuntime.onMessage('__native_showLoading', (_) => '');
      jsRuntime.onMessage('__native_hideLoading', (_) => '');

      // 模拟真实初始化顺序：SandboxRuntimeShims 先行，随后 HikerShimBridge 全量注入
      final runtimeShimRet = jsRuntime.evaluate('(function(global) {\n${SandboxRuntimeShims.build()}\n})(globalThis);');
      expect(runtimeShimRet.isError, isFalse, reason: runtimeShimRet.stringResult);

      final uiRet = jsRuntime.evaluate('(function(global) {\n${SandboxUiActionsScript.build()}\n})(globalThis);');
      expect(uiRet.isError, isFalse, reason: uiRet.stringResult);

      final shimsBundle = _resolveAsset('assets/shims/hiker-core-shim.bundle.js');
      await HikerShimBridge.injectUniversalShims(
        jsRuntime,
        assets: (crypto: '', shims: shimsBundle, template: '', cryptoJava: ''),
      );
    });

    tearDown(() {
      try {
        jsRuntime.dispose();
      } catch (_) {}
    });

    test('JavaAdapter(BookmarkFolderAdapter) preserves superclass methods and routes XPopup.asCustom click', () {
      final res = jsRuntime.evaluate('''
        (() => {
          var Bookmark = com.example.hikerview.model.Bookmark;
          var IconAdapter = com.example.hikerview.ui.home.view.BookmarkFolderAdapter;
          var CustomBottomRecyclerViewPopup = com.example.hikerview.ui.view.CustomBottomRecyclerViewPopup;
          var CustomCenterRecyclerViewPopup = com.example.hikerview.ui.view.CustomCenterRecyclerViewPopup;
          var XPopup = com.lxj.xpopup.XPopup;
          var R = com.example.hikerview.R;

          var booksList = new ArrayList();
          var b1 = new Bookmark();
          b1.setTitle('阅动漫源1');
          b1.setIcon('https://img/1.png');
          b1.setUrl('u1');
          var b2 = new Bookmark();
          b2.setTitle('阅动漫源2');
          b2.setIcon('https://img/2.png');
          b2.setUrl('u2');
          booksList.add(b1);
          booksList.add(b2);

          var picked = null;
          var iconAdapter = new JavaAdapter(IconAdapter, {
            onBindViewHolder(holder, i) {
              this.super\$onBindViewHolder(holder, i);
            },
            onItemMove(from, to) {
              var moved = booksList.remove(from);
              booksList.add(to, moved);
              this.notifyItemMoved(from, to);
            }
          }, getContext(), booksList, function(v, i) {
            var bm = booksList.get(i);
            picked = String(bm.getTitle());
            return 'hiker://empty';
          }, false);

          iconAdapter.setSelectedIndex(0);
          iconAdapter.notifyDataSetChanged();
          iconAdapter.notifyItemRemoved(0);

          var custom = new CustomBottomRecyclerViewPopup(getContext())
            .withTitle('当前源>阅动漫')
            .with([], 3, new CustomCenterRecyclerViewPopup.ClickListener({ click() {} }))
            .withOnCreateCallback(function(base) {
              var rv = base.findViewById(R.id.recyclerView);
              rv.setAdapter(iconAdapter);
            });

          new XPopup.Builder(getContext())
            .moveUpToKeyboard(false)
            .asCustom(custom)
            .show();

          var action = global.__uiActions[global.__uiActions.length - 1];
          var payload = action && action.payload ? action.payload : {};
          var m = String(payload.js || '').match(/__xpopupInvoke\\(([^,]+)/);
          if (m) {
            globalThis.__xpopupInvoke(JSON.parse(m[1]), 1, '阅动漫源2');
          }
          return JSON.stringify({
            selectedIdx: iconAdapter.getSelectedIndex(),
            actionName: action.action,
            title: payload.title,
            col: payload.col,
            bottom: payload.bottom,
            options: payload.options,
            picked: picked
          });
        })();
      ''');

      expect(res.isError, isFalse, reason: res.stringResult);
      final parsed = jsonDecode(res.stringResult) as Map<String, dynamic>;
      expect(parsed['selectedIdx'], 0);
      expect(parsed['actionName'], 'showSelectOptions');
      expect(parsed['title'], '当前源>阅动漫');
      expect(parsed['col'], 3);
      expect(parsed['bottom'], isTrue);
      expect(parsed['picked'], '阅动漫源2');
      final options = (parsed['options'] as List).cast<Map<String, dynamic>>();
      expect(options.length, 2);
      expect(options[0]['title'], '阅动漫源1');
      expect(options[1]['title'], '阅动漫源2');
      expect(uiActions.any((a) => a['action'] == 'showSelectOptions'), isTrue);
    });
  });
}
