import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/kernel/player_slot_bridge.dart';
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
        "permissions": ["player.read", "player.capture", "player.configure", "role.invoke", "host.navigate"]
      }
      ''';
      final ok = WebBundleManifest.parseAndValidate(validJson);
      expect(ok.errors, isEmpty);
      expect(ok.manifest, isNotNull);
      expect(ok.manifest!.permissions, containsAll(['player.capture', 'player.configure', 'role.invoke', 'host.navigate']));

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
        permissions: const ['player.read', 'storage.isolated', 'host.openUrl', 'host.toast', 'net.request'],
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

      WebBundleBridgeDispatcher.resetToastThrottleForTest();
      await dispatcher.dispatch('host.toast', {'message': 'hi'});
      expect(toasted, 'hi');
      final throttled = await dispatcher.dispatch('host.toast', {'message': 'spam'});
      expect(throttled['ok'], isFalse);

      const noToast = WebBundleBridgeDispatcher(providerId: 'bundle.notast', permissions: []);
      expect((await noToast.dispatch('host.toast', {'message': 'x'}))['ok'], isFalse);

      expect(await WebBundleBridgeDispatcher.validateHttpUri(Uri.parse('http://127.0.0.1:18100/mcp')), isNotNull);
      expect(await WebBundleBridgeDispatcher.validateHttpUri(Uri.parse('http://localhost/secret')), isNotNull);
      expect(await WebBundleBridgeDispatcher.validateHttpUri(Uri.parse('http://192.168.1.10/admin')), isNotNull);
      expect(await WebBundleBridgeDispatcher.validateHttpUri(Uri.parse('http://10.0.0.1/internal')), isNotNull);
      expect(await WebBundleBridgeDispatcher.validateHttpUri(Uri.parse('http://172.16.0.5/x')), isNotNull);
      expect(await WebBundleBridgeDispatcher.validateHttpUri(Uri.parse('http://169.254.169.254/latest/meta-data/')), isNotNull);
      expect(await WebBundleBridgeDispatcher.validateHttpUri(Uri.parse('http://[::1]/mcp')), isNotNull);
      expect(await WebBundleBridgeDispatcher.validateHttpUri(Uri.parse('https://example.com/api')), isNull);

      expect((await dispatcher.dispatch('http.request', {'url': 'file:///etc/passwd'}))['ok'], isFalse);
      expect((await dispatcher.dispatch('http.request', {'url': 'https://example.com', 'method': 'TRACE'}))['ok'], isFalse);
      expect((await dispatcher.dispatch('unknown.op', const {}))['ok'], isFalse);
      expect((await dispatcher.handleRawArgs(const []))['ok'], isFalse);
    });

    test('player.captureFrame enforces permission, format, size cap, token ownership and sanitization', () async {
      final bridge = PlayerSlotBridge.instance;
      bridge.resetForTest();
      bridge.publishSnapshot(
        const PlayerSlotContextSnapshot(title: 'Demo', positionMs: 12345),
        force: true,
      );

      final sampleBytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]);
      final token = bridge.attachHandler(
        (cmd, payload) async => true,
        frameCapturer: ({String format = 'image/jpeg'}) async {
          if (format == 'image/png') return Uint8List(PlayerSlotBridge.maxCapturedFrameBytes + 1);
          return sampleBytes;
        },
      );

      final denied = await bridge.captureFrame(grantedPermissions: const ['player.read']);
      expect(denied.ok, isFalse);

      final badFmt = await bridge.captureFrame(grantedPermissions: const ['player.capture'], format: 'image/webp');
      expect(badFmt.ok, isFalse);

      final tooBig = await bridge.captureFrame(grantedPermissions: const ['player.capture'], format: 'image/png');
      expect(tooBig.ok, isFalse);
      expect(tooBig.message, contains('1MB'));

      await Future<void>.delayed(const Duration(milliseconds: 550));
      final ok = await bridge.captureFrame(grantedPermissions: const ['player.capture']);
      expect(ok.ok, isTrue);
      expect(ok.data!['mimeType'], 'image/jpeg');
      expect(ok.data!['byteLength'], sampleBytes.length);
      expect(ok.data!['base64'], base64Encode(sampleBytes));
      expect(ok.data!['positionMs'], 12345);
      expect(ok.data!.containsKey('playUrl'), isFalse);
      expect(ok.data!.containsKey('headers'), isFalse);

      const deniedDispatcher = WebBundleBridgeDispatcher(providerId: 'cap.a', permissions: ['player.read']);
      expect((await deniedDispatcher.dispatch('player.captureFrame', const {}))['ok'], isFalse);

      final allowedDispatcher = WebBundleBridgeDispatcher(
        providerId: 'cap.a',
        permissions: const ['player.capture'],
        frameCapturer: ({format = 'image/jpeg', timeoutMs = 3000, maxWidth, quality = 80}) => bridge.captureFrame(
          grantedPermissions: const ['player.capture'],
          format: format,
          timeoutMs: timeoutMs,
          maxWidth: maxWidth,
          quality: quality,
        ),
      );
      final viaBridge = await allowedDispatcher.dispatch('player.captureFrame', {'format': 'image/jpeg'});
      expect(viaBridge['ok'], isFalse);
      expect('${viaBridge['message']}', contains('频繁'));

      await Future<void>.delayed(const Duration(milliseconds: 550));
      final viaBridgeAfterWait = await allowedDispatcher.dispatch('player.captureFrame', {'format': 'image/jpeg'});
      expect(viaBridgeAfterWait['ok'], isTrue);
      expect(viaBridgeAfterWait['data']['base64'], base64Encode(sampleBytes));

      bridge.detachHandler(token + 999);
      await Future<void>.delayed(const Duration(milliseconds: 550));
      expect((await bridge.captureFrame(grantedPermissions: const ['player.capture'])).ok, isTrue);

      bridge.detachHandler(token);
      expect((await bridge.captureFrame(grantedPermissions: const ['player.capture'])).ok, isFalse);
      bridge.resetForTest();
    });

    test('player.getCapabilities and player.configure enforce permissions, allowlist and bounds', () async {
      final bridge = PlayerSlotBridge.instance;
      bridge.resetForTest();
      Map<String, dynamic>? forwardedPatch;

      final token = bridge.attachHandler(
        (cmd, payload) async => true,
        capabilitiesProvider: () => {
          'kind': 'video',
          'hwdecMode': 'auto',
          'volume': 75.0,
          'audioTracks': [{'id': '1', 'title': 'ZH', 'language': 'chi'}],
        },
        configApplier: (patch) async {
          forwardedPatch = patch;
          final applied = Map<String, dynamic>.from(patch)..remove('overlayHidden');
          final rejected = patch.containsKey('overlayHidden') ? ['overlayHidden'] : <String>[];
          return (ok: applied.isNotEmpty, message: 'ok', applied: applied, rejected: rejected);
        },
      );

      expect(bridge.getCapabilities(grantedPermissions: const []).ok, isFalse);
      final caps = bridge.getCapabilities(grantedPermissions: const ['player.read']);
      expect(caps.ok, isTrue);
      expect(caps.data!['hwdecMode'], 'auto');
      expect(caps.data!['allowedConfigureKeys'], contains('hwdec'));
      expect(caps.data!['allowedHwdecModes'], contains('no'));

      expect((await bridge.configure(grantedPermissions: const ['player.read'], patch: {'hwdec': 'no'})).ok, isFalse);

      final cfg = await bridge.configure(
        grantedPermissions: const ['player.configure'],
        patch: {
          'hwdec': 'no',
          'volume': 80,
          'playbackRate': 1.5,
          'audioDelayMs': -200,
          'muted': false,
          'overlayHidden': true,
          'script': 'evil.lua',
          'log-file': '/tmp/pwn.log',
          'demuxer-lavf-o': 'bad',
        },
      );
      expect(cfg.ok, isTrue);
      expect(forwardedPatch!.containsKey('script'), isFalse);
      expect(forwardedPatch!.containsKey('log-file'), isFalse);
      expect(forwardedPatch!['hwdec'], 'no');
      expect(cfg.data['rejected'], containsAll(['script', 'log-file', 'demuxer-lavf-o', 'overlayHidden']));
      expect((cfg.data['applied'] as Map).keys, containsAll(['hwdec', 'volume', 'playbackRate', 'audioDelayMs', 'muted']));

      final badBounds = await bridge.configure(
        grantedPermissions: const ['player.configure'],
        patch: {'volume': 999, 'hwdec': 'arbitrary_driver'},
      );
      expect(badBounds.ok, isFalse);
      expect(badBounds.data['rejected'], containsAll(['volume', 'hwdec']));

      final dispatcher = WebBundleBridgeDispatcher(
        providerId: 'cfg.a',
        permissions: const ['player.read', 'player.configure'],
        capabilitiesProvider: () => bridge.getCapabilities(grantedPermissions: const ['player.read']),
        configApplier: (patch) => bridge.configure(grantedPermissions: const ['player.configure'], patch: patch),
      );
      expect((await dispatcher.dispatch('player.getCapabilities', const {}))['ok'], isTrue);
      final viaBridge = await dispatcher.dispatch('player.configure', {'patch': {'hwdec': 'auto'}});
      expect(viaBridge['ok'], isTrue);

      const deniedDispatcher = WebBundleBridgeDispatcher(providerId: 'cfg.b', permissions: ['player.read']);
      expect((await deniedDispatcher.dispatch('player.configure', {'patch': {'hwdec': 'no'}}))['ok'], isFalse);

      bridge.detachHandler(token);
      expect(bridge.getCapabilities(grantedPermissions: const ['player.read']).ok, isFalse);
      bridge.resetForTest();
    });

    test('storage enforces key/value limits and permissionsProvider supports live revocation', () async {
      var perms = <String>['storage.isolated'];
      final kv = <String, String>{};
      final dispatcher = WebBundleBridgeDispatcher(
        providerId: 'live.perm',
        permissions: perms,
        permissionsProvider: () => perms,
        storageGet: (k) async => kv[k],
        storageSet: (k, v) async => kv[k] = v,
        storageRemove: (k) async => kv.remove(k),
      );

      expect((await dispatcher.dispatch('storage.set', {'key': '', 'value': 'a'}))['ok'], isFalse);
      expect((await dispatcher.dispatch('storage.set', {'key': 'big', 'value': 'x' * 70000}))['ok'], isFalse);
      expect((await dispatcher.dispatch('storage.set', {'key': 'ok', 'value': 'v1'}))['ok'], isTrue);
      expect((await dispatcher.dispatch('storage.get', {'key': 'ok'}))['data'], 'v1');

      perms = const [];
      expect((await dispatcher.dispatch('storage.get', {'key': 'ok'}))['ok'], isFalse);
      expect(await WebBundleBridgeDispatcher.validateHttpUri(Uri.parse('http://127.0.0.1:18100/mcp')), isNotNull);
    });
  });
}
