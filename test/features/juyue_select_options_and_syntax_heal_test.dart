import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/engine/bridge/filesystem_path_resolver.dart';
import 'package:deepcloud_mobile/core/engine/hiker_github_mirror_router.dart';
import 'package:deepcloud_mobile/core/engine/hiker_ui_actions.dart';
import 'package:deepcloud_mobile/core/engine/isolate/isolate_assets_and_storage.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_module_loader.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_sandbox_kernel.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_shim_bridge.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_storage_bridge.dart';
import 'package:deepcloud_mobile/core/router/action_dialog_helper.dart';
import 'package:deepcloud_mobile/core/router/action_models.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HikerUiActions showSelectOptions isolation', () {
    test('applyActions ignores showSelectOptions/backToHome/setPageReverse', () {
      final initial = [
        RuleItem(title: '切源', url: 'hiker://empty', colType: ArticleColType.icon5),
      ];
      final actions = [
        HikerUiAction(
          action: 'showSelectOptions',
          payload: {
            'title': '当前: 测试源  合计:10',
            'options': [
              {'title': 'A'},
              {'title': 'B'},
            ],
          },
        ),
        HikerUiAction(action: 'backToHome'),
        HikerUiAction(action: 'setPageReverse', payload: true),
      ];

      final next = HikerUiActions.applyActions(initial, actions);
      expect(next.length, 1);
      expect(next.first.title, '切源');
    });

    test('extractOptionLabels & buildSelectCallbackScript handle object options', () {
      final labels = ActionDialogHelper.extractOptionLabels([
        {'title': '源A', 'icon': 'https://a.png'},
        {'name': '源B'},
        '源C',
      ]);
      expect(labels, ['源A', '源B', '源C']);

      final script = ActionDialogHelper.buildSelectCallbackScript(
        'return input + "#" + MY_INDEX;',
        const HikerSelectResult(value: '源B', index: 1),
      );
      expect(script.contains('var MY_INDEX = 1;'), isTrue);
      expect(script.contains('"源B"'), isTrue);
    });
  });

  group('QuickJS new Function syntax self-heal & shims', () {
    test('new Function self-heals {,, trailing }}, let param & duplicate let', () {
      final jsRuntime = QuickJsRuntime2(stackSize: 256 * 1024)..enableHandlePromises();
      final env = HikerSandboxKernel.buildEnvironmentScript(
        ruleJson: '{"title":"test","url":"hiker://empty"}',
        pageListJson: '[]',
        currentUrlJson: '"hiker://empty"',
        page: 1,
        myCateJson: '""',
        inputJson: '""',
        keywordJson: '""',
        myTypeJson: '"home"',
        myIndex: null,
        ruleUrlJson: '"hiker://empty"',
        defaultUaJson: '"Mozilla/5.0"',
        myParamsJson: '{}',
        htmlJson: '""',
        varCacheJson: '{}',
        preloadedUrlJson: '"hiker://empty"',
      );
      jsRuntime.evaluate(env);
      HikerModuleLoader.inject(
        jsRuntime,
        subPages: {},
        rawPages: {},
        evalPrivateKeys: const [],
      );

      final res = jsRuntime.evaluate('''
        (() => {
          const fn1 = new Function("let parse = {, host: 'https://a.test', fn: function(url) { let { url } = { url: 'ok' }; return url; }}; return parse;");
          const p1 = fn1();
          const fn1b = new Function("let parse = { host: 'https://b.test' }}; return parse;");
          const p1b = fn1b();
          const fn2 = new Function("let list = [1, 2]; for (var list of list) {} return list;");
          const p2 = fn2();
          const hasFc = (typeof globalThis.fc === 'function' && globalThis.fc === globalThis.fetchCache);
          const hasTask = (typeof globalThis.registerTask === 'function' && typeof globalThis.unRegisterTask === 'function');
          return JSON.stringify({ host: p1.host, hostB: p1b.host, fnRet: p1.fn('x'), p2, hasFc, hasTask });
        })()
      ''');

      expect(res.isError, isFalse, reason: res.stringResult);
      expect(res.stringResult.contains('"host":"https://a.test"'), isTrue);
      expect(res.stringResult.contains('"hostB":"https://b.test"'), isTrue);
      expect(res.stringResult.contains('"fnRet":"ok"'), isTrue);
      expect(res.stringResult.contains('"p2":2'), isTrue);
      expect(res.stringResult.contains('"hasFc":true'), isTrue);
      expect(res.stringResult.contains('"hasTask":true'), isTrue);
      jsRuntime.dispose();
    });

    test('log2 recursion guard prevents stack overflow when script sets log = log2 & failed require does not poison cache', () async {
      final jsRuntime = QuickJsRuntime2(stackSize: 256 * 1024)..enableHandlePromises();
      final env = HikerSandboxKernel.buildEnvironmentScript(
        ruleJson: '{"title":"test","url":"hiker://empty"}',
        pageListJson: '[]',
        currentUrlJson: '"hiker://empty"',
        page: 1,
        myCateJson: '""',
        inputJson: '""',
        keywordJson: '""',
        myTypeJson: '"home"',
        myIndex: null,
        ruleUrlJson: '"hiker://empty"',
        defaultUaJson: '"Mozilla/5.0"',
        myParamsJson: '{}',
        htmlJson: '""',
        varCacheJson: '{}',
        preloadedUrlJson: '"hiker://empty"',
      );
      jsRuntime.evaluate(env);
      await HikerShimBridge.injectUniversalShims(
        jsRuntime,
        assets: (
          crypto: File('assets/shims/crypto-js.js').readAsStringSync(),
          shims: File('assets/shims/hiker-core-shim.bundle.js').readAsStringSync(),
          template: '',
          cryptoJava: '',
        ),
      );
      HikerModuleLoader.inject(
        jsRuntime,
        subPages: {
          'parseMock': 'js:\nlet log = typeof log2 == "undefined" ? log : log2;\nlog("inside SrcParse mock");',
          'flakyMod': 'js:\nif (!globalThis.__flakyReady) { throw new Error("transient error"); }\nfunction recoveredFn() { return 42; }\n\$.exports = { recoveredFn };',
        },
        rawPages: {},
        evalPrivateKeys: const [],
      );

      final res = jsRuntime.evaluate('''
        (() => {
          require('hiker://page/parseMock');
          log('after parseMock');

          require('hiker://page/flakyMod');
          globalThis.__flakyReady = true;
          var mod2 = require('hiker://page/flakyMod');
          return JSON.stringify({
            recovered: typeof recoveredFn === 'function' ? recoveredFn() : -1,
            modRecovered: mod2 && typeof mod2.recoveredFn === 'function' ? mod2.recoveredFn() : -1,
          });
        })()
      ''');

      expect(res.isError, isFalse, reason: res.stringResult);
      expect(res.stringResult.contains('"recovered":42'), isTrue);
      expect(res.stringResult.contains('"modRecovered":42'), isTrue);
      jsRuntime.dispose();
    });
  });

  group('HikerGithubMirrorRouter candidate ordering & failure memory', () {
    test('strips broken nested proxy and preserves non-HTML validation', () {
      final list = HikerGithubMirrorRouter.buildCandidateUrls(
        'http://dead.proxy.local:8888/https://raw.githubusercontent.com/u/r/main/f.js',
      );
      expect(list.first, 'http://dead.proxy.local:8888/https://raw.githubusercontent.com/u/r/main/f.js');
      expect(list.contains('https://gh-proxy.com/https://raw.githubusercontent.com/u/r/main/f.js'), isTrue);
      expect(list.last, 'https://raw.githubusercontent.com/u/r/main/f.js');

      HikerGithubMirrorRouter.markFailed('http://dead.proxy.local:8888/https://raw.githubusercontent.com/u/r/main/f.js');
      final afterFail = HikerGithubMirrorRouter.buildCandidateUrls(
        'https://raw.githubusercontent.com/u/r/main/f.js',
      );
      expect(afterFail.any((u) => u.contains('dead.proxy.local')), isFalse);
      expect(HikerGithubMirrorRouter.isMirrorHtmlError('<!DOCTYPE html><html>err'), isTrue);
      expect(HikerGithubMirrorRouter.isMirrorHtmlError('var a = 1;'), isFalse);
    });
  });

  group('HikerStorageBridge clearVarMemoryCache & enqueueVarWrite removal', () {
    test('clearing variable with null removes key instead of writing empty string', () async {
      HikerStorageBridge.clearMemoryCache();
      await IsolateAssetsAndStorage.enqueueVarWrite('一级源接口信息', '{"id":"1"}', '聚阅');
      expect(HikerStorageBridge.getMyVar('一级源接口信息', '', '聚阅'), '{"id":"1"}');

      await IsolateAssetsAndStorage.enqueueVarWrite('一级源接口信息', null, '聚阅');
      expect(HikerStorageBridge.getMyVar('一级源接口信息', 'MISSING', '聚阅'), 'MISSING');
      expect(HikerStorageBridge.scopedSnapshot('聚阅').containsKey('聚阅@一级源接口信息'), isFalse);
    });
  });

  group('FilesystemPathResolver & sandbox readFile regression', () {
    test('writeFile(getPath(...)) works for non-existent file:// target and readFile preserves JS containing [object Object]', () async {
      final tempDir = Directory.systemTemp.createTempSync('dc_fs_reg_');
      final prevRoot = EngineFileSystemBridge.persistentRootDirectory;
      EngineFileSystemBridge.setPersistentRootDirectory(tempDir.path);
      final jsRuntime = getJavascriptRuntime();
      try {
        // 1. Direct resolver check for getPath -> writeFile non-existent nested target
        const rawHikerPath = 'hiker://files/rules/dzHouse/html/二级X5样式.html';
        final target = FilesystemPathResolver.resolveHikerFile(
          Uri.file('${tempDir.path}${Platform.pathSeparator}rules${Platform.pathSeparator}dzHouse${Platform.pathSeparator}html${Platform.pathSeparator}二级X5样式.html').toString(),
          ruleFilesDirectory: tempDir.path,
        );
        expect(target, isNotNull);
        expect(target!.path.startsWith(tempDir.path), isTrue);

        // 2. Full QuickJS getPath + writeFile + fileExist + readFile roundtrip
        jsRuntime.evaluate(HikerSandboxKernel.buildMicroKernelScript());
        EngineFileSystemBridge.registerChannels(
          jsRuntime,
          ruleFilesDirectory: tempDir.path,
          isDisposed: () => false,
        );
        jsRuntime.evaluate(HikerSandboxKernel.buildEnvironmentScript(
          ruleJson: '{"title":"聚阅","url":"hiker://empty"}',
          pageListJson: '[]',
          currentUrlJson: '"hiker://empty"',
          page: 1,
          myCateJson: '""',
          inputJson: '""',
          keywordJson: '""',
          myTypeJson: '"home"',
          myIndex: null,
          ruleUrlJson: '"hiker://empty"',
          defaultUaJson: '"Mozilla/5.0"',
          myParamsJson: '{}',
          htmlJson: '""',
          varCacheJson: '{}',
          preloadedUrlJson: '"hiker://empty"',
        ));

        final out = jsRuntime.evaluate('''
          (() => {
            var p = getPath(${'"$rawHikerPath"'});
            writeFile(p, '<html>bg_maker</html>');
            var exists = fileExist(p);
            var txtPath = 'hiker://files/rules/Src/Juyue/jiekou/sample.txt';
            writeFile(txtPath, 'function isObj(x){ return Object.prototype.toString.call(x) === "[object Object]"; }');
            writeFile('hiker://files/bad.txt', '[object Object]');
            return JSON.stringify({
              exists: exists,
              html: readFile(p),
              jsWithObjLiteral: readFile(txtPath),
              literalCorrupt: readFile('hiker://files/bad.txt'),
            });
          })()
        ''');
        expect(out.isError, isFalse, reason: out.stringResult);
        expect(out.stringResult.contains('"exists":true'), isTrue);
        expect(out.stringResult.contains('bg_maker'), isTrue);
        expect(out.stringResult.contains('Object.prototype.toString.call'), isTrue);
        expect(out.stringResult.contains('"literalCorrupt":""'), isTrue);
      } finally {
        EngineFileSystemBridge.setPersistentRootDirectory(prevRoot);
        jsRuntime.dispose();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      }
    });
  });
}
