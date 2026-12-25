import 'dart:ui' show Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/kernel/web_bundle_bridge_dispatcher.dart';
import 'package:deepcloud_mobile/core/kernel/web_bundle_manifest.dart';

void main() {
  group('WebBundleManifest permissions', () {
    test('accepts role.invoke and host.navigate while rejecting unknown permissions', () {
      const validJson = '''
      {
        "schemaVersion": 1,
        "id": "demo.bridge.test",
        "name": "测试包",
        "version": "1.0.0",
        "entryHtml": "index.html",
        "slots": [{"slot": "sidebar.panel", "label": "面板"}],
        "permissions": ["player.read", "role.invoke", "host.navigate"]
      }
      ''';
      final ok = WebBundleManifest.parseAndValidate(validJson);
      expect(ok.errors, isEmpty);
      expect(ok.manifest, isNotNull);
      expect(ok.manifest!.permissions, containsAll(['role.invoke', 'host.navigate']));

      const badJson = '''
      {
        "schemaVersion": 1,
        "id": "demo.bridge.bad",
        "name": "非法权限包",
        "entryHtml": "index.html",
        "slots": [{"slot": "sidebar.panel", "label": "面板"}],
        "permissions": ["role.invoke", "shell.exec"]
      }
      ''';
      final bad = WebBundleManifest.parseAndValidate(badJson);
      expect(bad.manifest, isNull);
      expect(bad.errors.join(' '), contains('shell.exec'));
    });
  });

  group('WebBundleBridgeDispatcher', () {
    test('host.themeTokens works without extra permissions and formats hex colors', () async {
      final dispatcher = WebBundleBridgeDispatcher(
        providerId: 'demo.p1',
        permissions: const [],
        themeTokensProvider: () => {
          'isDark': true,
          'brightness': 'dark',
          'primary': WebBundleBridgeDispatcher.hexColor(const Color(0xFF12AB34)),
          'background': '#0F1115',
          'surface': '#181B22',
          'onSurface': '#F5F7FA',
          'border': '#2D3340',
        },
      );

      final res = await dispatcher.handleRawArgs([
        {'method': 'host.themeTokens'},
      ]);
      expect(res['ok'], isTrue);
      expect(res['data']['isDark'], isTrue);
      expect(res['data']['primary'], '#12AB34');

      const fallback = WebBundleBridgeDispatcher(providerId: 'x', permissions: []);
      final fbRes = await fallback.dispatch('host.themeTokens', const {});
      expect(fbRes['ok'], isTrue);
      expect(fbRes['data']['brightness'], 'light');
    });

    test('host.callRole enforces role.invoke permission, args, and error wrapping', () async {
      const denied = WebBundleBridgeDispatcher(
        providerId: 'demo.p1',
        permissions: ['player.read'],
      );
      expect((await denied.dispatch('host.callRole', {'role': 'lyrics-provider', 'pipeline': 'search'}))['ok'], isFalse);

      String? capturedRole;
      String? capturedPipe;
      Map<String, dynamic>? capturedParams;
      final allowed = WebBundleBridgeDispatcher(
        providerId: 'demo.p1',
        permissions: const ['role.invoke'],
        roleInvoker: ({required role, required pipeline, required params, required mode, required protocol}) async {
          capturedRole = role;
          capturedPipe = pipeline;
          capturedParams = params;
          if (pipeline == 'boom') throw StateError('boom');
          return {'items': [1, 2]};
        },
      );

      final missingArgs = await allowed.dispatch('host.callRole', {'role': 'lyrics-provider'});
      expect(missingArgs['ok'], isFalse);

      final ok = await allowed.dispatch('host.callRole', {
        'role': 'lyrics-provider',
        'pipeline': 'fetchLyrics',
        'params': {'title': 'demo'},
      });
      expect(ok['ok'], isTrue);
      expect(ok['data'], {'items': [1, 2]});
      expect(capturedRole, 'lyrics-provider');
      expect(capturedPipe, 'fetchLyrics');
      expect(capturedParams, {'title': 'demo'});

      final err = await allowed.dispatch('host.callRole', {
        'role': 'lyrics-provider',
        'pipeline': 'boom',
      });
      expect(err['ok'], isFalse);
      expect('${err['message']}', contains('boom'));
    });

    test('host.navigate enforces permission and strict tool allowlist', () async {
      const denied = WebBundleBridgeDispatcher(providerId: 'demo.p1', permissions: []);
      expect((await denied.dispatch('host.navigate', {'tool': 'open_search', 'args': {'keyword': 'a'}}))['ok'], isFalse);

      String? navigatedTool;
      Map<String, dynamic>? navigatedArgs;
      final allowed = WebBundleBridgeDispatcher(
        providerId: 'demo.p1',
        permissions: const ['host.navigate'],
        navigatorInvoker: (tool, args) async {
          navigatedTool = tool;
          navigatedArgs = args;
          return (ok: true, message: 'ok', data: {'route': '/search'});
        },
      );

      final blocked = await allowed.dispatch('host.navigate', {'tool': 'save_rule'});
      expect(blocked['ok'], isFalse);
      expect('${blocked['message']}', contains('白名单'));

      final ok = await allowed.dispatch('host.navigate', {
        'tool': 'open_search',
        'args': {'keyword': 'matrix'},
      });
      expect(ok['ok'], isTrue);
      expect(navigatedTool, 'open_search');
      expect(navigatedArgs, {'keyword': 'matrix'});
      expect(ok['data'], {'route': '/search'});
    });

    test('media.play enforces player.control and delegates play command', () async {
      const denied = WebBundleBridgeDispatcher(providerId: 'demo.p1', permissions: ['player.read']);
      expect((await denied.dispatch('media.play', {'url': 'https://example.com/v.mp4'}))['ok'], isFalse);

      String? lastCmd;
      Map<String, dynamic>? lastPayload;
      final allowed = WebBundleBridgeDispatcher(
        providerId: 'demo.p1',
        permissions: const ['player.control'],
        playerCommand: (command, payload) async {
          lastCmd = command;
          lastPayload = payload;
          return (ok: true, message: 'playing');
        },
      );

      final res = await allowed.dispatch('media.play', {'title': 'demo'});
      expect(res['ok'], isTrue);
      expect(lastCmd, 'play');
      expect(lastPayload?['command'], 'play');
      expect(lastPayload?['title'], 'demo');
    });

    test('preserves getContext, storage isolation, openUrl, toast, http.request guards', () async {
      final store = <String, String>{};
      String? toasted;
      Uri? launched;
      final dispatcher = WebBundleBridgeDispatcher(
        providerId: 'bundle.a',
        permissions: const ['player.read', 'storage.isolated', 'host.openUrl', 'net.request'],
        readOnlyContextProvider: () => {'slot': 'sidebar.panel'},
        playerSnapshotProvider: () => {'title': 'Ep 1'},
        storageGet: (k) async => store[k],
        storageSet: (k, v) async => store[k] = v,
        storageRemove: (k) async => store.remove(k),
        openUrl: (uri) async {
          launched = uri;
          return true;
        },
        showToast: (m) => toasted = m,
      );

      final ctx = await dispatcher.dispatch('getContext', const {});
      expect(ctx['data'], {'slot': 'sidebar.panel', 'player': {'title': 'Ep 1'}});

      await dispatcher.dispatch('storage.set', {'key': 'k1', 'value': 'v1'});
      expect(store.containsKey('slot_bundle:bundle.a:k1'), isTrue);
      expect((await dispatcher.dispatch('storage.get', {'key': 'k1'}))['data'], 'v1');
      await dispatcher.dispatch('storage.remove', {'key': 'k1'});
      expect(store, isEmpty);

      expect((await dispatcher.dispatch('host.openUrl', {'url': 'javascript:alert(1)'}))['ok'], isFalse);
      expect((await dispatcher.dispatch('host.openUrl', {'url': 'https://example.com'}))['ok'], isTrue);
      expect(launched?.host, 'example.com');

      await dispatcher.dispatch('host.toast', {'message': 'hi'});
      expect(toasted, 'hi');

      expect((await dispatcher.dispatch('http.request', {'url': 'file:///etc/passwd'}))['ok'], isFalse);
      expect((await dispatcher.dispatch('http.request', {'url': 'https://example.com', 'method': 'TRACE'}))['ok'], isFalse);
      expect((await dispatcher.dispatch('unknown.op', const {}))['ok'], isFalse);
      expect((await dispatcher.handleRawArgs(const []))['ok'], isFalse);
    });
  });
}
