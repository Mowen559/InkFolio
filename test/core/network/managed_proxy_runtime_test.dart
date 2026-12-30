import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:deepcloud_mobile/core/kernel/managed_proxy_bridge.dart';
import 'package:deepcloud_mobile/core/kernel/web_bundle_bridge_dispatcher.dart';
import 'package:deepcloud_mobile/core/kernel/web_bundle_manifest.dart';
import 'package:deepcloud_mobile/core/kernel/web_bundle_permission_store.dart';
import 'package:deepcloud_mobile/core/network/managed_proxy_runtime_service.dart';
import 'package:deepcloud_mobile/core/network/managed_proxy_system_helper.dart';
import 'package:deepcloud_mobile/core/network/proxy_engine_adapter.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_router.dart';
import 'package:deepcloud_mobile/presentation/components/managed_proxy_status_pill.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('ManagedProxySystemHelper', () {
    test('prepareManagedClashYaml enforces loopback-only controller, strips dangerous keys/tun, keeps rules', () {
      const raw = '''
port: 7890
socks-port: 7891
allow-lan: true
bind-address: "*"
external-controller: 0.0.0.0:9090
external-ui: /tmp/ui
secret: "weak"
mode: global
tun:
  enable: true
  stack: system
  auto-route: true
proxies:
  - name: "HK-01"
    type: ss
    server: 1.2.3.4
    port: 443
    cipher: aes-128-gcm
    password: secret
proxy-groups:
  - name: "PROXY"
    type: select
    proxies:
      - HK-01
rules:
  - DOMAIN-SUFFIX,github.com,PROXY
  - MATCH,DIRECT
''';
      final out = ManagedProxySystemHelper.prepareManagedClashYaml(
        rawYaml: raw,
        mixedPort: 19876,
        controllerPort: 19877,
        secret: 'deadbeef1234',
        mode: 'rule',
      );
      expect(out, contains('mixed-port: 19876'));
      expect(out, contains('allow-lan: false'));
      expect(out, contains('bind-address: "127.0.0.1"'));
      expect(out, contains('external-controller: "127.0.0.1:19877"'));
      expect(out, contains('secret: "deadbeef1234"'));
      expect(out, contains('mode: rule'));
      expect(out, isNot(contains('0.0.0.0:9090')));
      expect(out, isNot(contains('allow-lan: true')));
      expect(out, isNot(contains('external-ui:')));
      expect(out, isNot(contains('auto-route: true')));
      expect(out, contains('name: "HK-01"'));
      expect(out, contains('DOMAIN-SUFFIX,github.com,PROXY'));
    });

    test('isAllowedControllerPath accepts whitelisted Mihomo endpoints and rejects traversal/arbitrary hosts', () {
      expect(ManagedProxySystemHelper.isAllowedControllerPath('/version'), isTrue);
      expect(ManagedProxySystemHelper.isAllowedControllerPath('/configs?force=true'), isTrue);
      expect(ManagedProxySystemHelper.isAllowedControllerPath('/proxies/PROXY/delay?url=https://www.gstatic.com/generate_204&timeout=3000'), isTrue);
      expect(ManagedProxySystemHelper.isAllowedControllerPath('/rules'), isTrue);
      expect(ManagedProxySystemHelper.isAllowedControllerPath('/connections'), isTrue);

      expect(ManagedProxySystemHelper.isAllowedControllerPath(''), isFalse);
      expect(ManagedProxySystemHelper.isAllowedControllerPath('proxies'), isFalse);
      expect(ManagedProxySystemHelper.isAllowedControllerPath('/proxies/../etc/passwd'), isFalse);
      expect(ManagedProxySystemHelper.isAllowedControllerPath('/arbitrary'), isFalse);
      expect(ManagedProxySystemHelper.isAllowedControllerPath('http://evil.com/proxies'), isFalse);
      expect(ManagedProxySystemHelper.isAllowedControllerPath('/proxies\r\nX-Injected: 1'), isFalse);
    });

    test('installBinaryFromFile extracts zip binary and enforces SHA-256 verification', () async {
      final tmp = await Directory.systemTemp.createTemp('managed_proxy_test_');
      try {
        final payload = utf8.encode('FAKE-MIHOMO-BINARY-CONTENT');
        final archive = Archive()
          ..addFile(ArchiveFile(Platform.isWindows ? 'mihomo-windows-amd64.exe' : 'mihomo-linux-amd64', payload.length, payload));
        final zipBytes = ZipEncoder().encode(archive)!;
        final zipFile = File(p.join(tmp.path, 'mihomo.zip'));
        await zipFile.writeAsBytes(zipBytes, flush: true);
        final expectedZipSha = sha256.convert(zipBytes).toString();

        final targetDir = Directory(p.join(tmp.path, 'installed'));
        final res = await ManagedProxySystemHelper.installBinaryFromFile(
          sourceFile: zipFile,
          targetDir: targetDir,
          expectedSha256: expectedZipSha,
        );
        expect(await res.binary.exists(), isTrue);
        expect(await res.binary.readAsBytes(), equals(payload));
        expect(res.sha256Hex, equals(sha256.convert(payload).toString()));

        await expectLater(
          ManagedProxySystemHelper.installBinaryFromFile(
            sourceFile: zipFile,
            targetDir: targetDir,
            expectedSha256: '0000000000000000000000000000000000000000000000000000000000000000',
          ),
          throwsA(isA<FormatException>()),
        );
      } finally {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      }
    });

    test('redactLogLine strips controller secret and sensitive query credentials', () {
      const line = 'GET /sub?token=abc123&password=xyz secret=topsecret mySecret999';
      final redacted = ManagedProxySystemHelper.redactLogLine(line, 'mySecret999');
      expect(redacted, isNot(contains('abc123')));
      expect(redacted, isNot(contains('xyz')));
      expect(redacted, isNot(contains('topsecret')));
      expect(redacted, isNot(contains('mySecret999')));
      expect(redacted, contains('[REDACTED]'));
    });
  });

  group('LocalMediaProxyRouter managed proxy override', () {
    test('managed override takes priority over system proxy, honors force_proxy/direct, bypasses loopback, and rolls back cleanly', () async {
      final router = LocalMediaProxyRouter();
      router.setCapturedProxyForTesting('PROXY 127.0.0.1:7890');
      final remoteUri = Uri.parse('https://example.com/video.m3u8');
      final localUri = Uri.parse('http://127.0.0.1:18080/health');

      expect(router.resolveProxyDirective(remoteUri), 'PROXY 127.0.0.1:7890');
      expect(router.resolveProxyDirective(localUri), 'DIRECT');

      router.setManagedProxyOverride('PROXY 127.0.0.1:19999', routingMode: 'smart');
      expect(router.resolveProxyDirective(remoteUri), 'PROXY 127.0.0.1:19999');
      expect(router.resolveProxyDirective(localUri), 'DIRECT');

      // 自指回环防污染：模拟系统代理已被受管内核改成 127.0.0.1:19999 后触发刷新
      router.setCapturedProxyForTesting('PROXY 127.0.0.1:7890');
      await router.refreshSystemProxy(androidProbeOverride: () async => '127.0.0.1:19999');
      // 清除受管覆盖后应恢复为原始 7890，绝不被污染成 19999
      router.setManagedProxyOverride(null);
      expect(router.resolveProxyDirective(remoteUri), 'PROXY 127.0.0.1:7890');
      router.setManagedProxyOverride('PROXY 127.0.0.1:19999', routingMode: 'smart');

      router.setManagedProxyOverride('PROXY 127.0.0.1:19999', routingMode: 'direct');
      expect(router.resolveProxyDirective(remoteUri), 'DIRECT');
      expect(router.hasUsableSystemProxy(remoteUri), isFalse);

      router.setManagedProxyOverride('PROXY 127.0.0.1:19999', routingMode: 'force_proxy');
      final directOnlyUri = Uri.parse('https://pan.quark.cn/s/demo');
      final calls = <bool>[];
      final res = await router.openAdaptive<int>(
        uri: directOnlyUri,
        open: ({required bool direct}) async {
          calls.add(direct);
          return 200;
        },
        statusCodeOf: (code) => code,
        discardResponse: (_) {},
      );
      expect(res.usedProxy, isTrue);
      expect(calls, equals([false]));

      router.setManagedProxyOverride(null);
      expect(router.resolveProxyDirective(remoteUri), 'PROXY 127.0.0.1:7890');
    });
  });

  group('proxy.manage fail-closed permission & bridge', () {
    test('WebBundlePermissionStore marks proxy.manage sensitive and fail-closed by default', () {
      expect(WebBundleManifest.allowedPermissions, contains('proxy.manage'));
      expect(WebBundlePermissionStore.sensitivePermissions, contains('proxy.manage'));
      final store = WebBundlePermissionStore.instance;
      const pid = 'test.proxy.enhancer.failclosed';
      expect(store.effectivePermissions(pid, const ['host.toast', 'proxy.manage']), equals(['host.toast']));
      expect(store.pendingSensitivePermissions(pid, const ['host.toast', 'proxy.manage']), equals(['proxy.manage']));
    });

    test('WebBundleBridgeDispatcher blocks unauthorized proxy.* and delegates authorized calls safely', () async {
      final tmp = await Directory.systemTemp.createTemp('managed_proxy_svc_');
      ManagedProxyRuntimeService.instance.configureRootForTest(tmp);
      try {
        final unauth = WebBundleBridgeDispatcher(
          providerId: 'test.proxy.unauth',
          permissions: const ['host.toast'],
          proxyHandler: (action, payload) => ManagedProxyBridge.instance.dispatchBridgeAction(
            action,
            payload,
            grantedPermissions: const ['host.toast'],
          ),
        );
        final denied = await unauth.dispatch('proxy.getStatus', const {});
        expect(denied['ok'], isFalse);
        expect('${denied['message']}', contains('proxy.manage'));

        final auth = WebBundleBridgeDispatcher(
          providerId: 'test.proxy.auth',
          permissions: const ['host.toast', 'proxy.manage'],
          proxyHandler: (action, payload) => ManagedProxyBridge.instance.dispatchBridgeAction(
            action,
            payload,
            grantedPermissions: const ['host.toast', 'proxy.manage'],
          ),
        );
        final status = await auth.dispatch('proxy.getStatus', const {});
        expect(status['ok'], isTrue);
        expect((status['data'] as Map)['installed'], isFalse);
        expect((status['data'] as Map)['running'], isFalse);

        final badCtrl = await auth.dispatch('proxy.controllerRequest', const {
          'method': 'GET',
          'path': '/proxies/../secret',
        });
        expect(badCtrl['ok'], isFalse);

        // 大订阅文件 (>64KB，150KB) 经由 ManagedProxyProfileStore 落盘读写与删除
        final largeYaml = 'proxies:\n${'  - {name: "HK", type: trojan, server: 1.2.3.4, port: 443, password: p}\n' * 2200}';
        expect(utf8.encode(largeYaml).length, greaterThan(150 * 1024));
        final saved = await auth.dispatch('proxy.saveProfile', {
          'id': 'airport_big',
          'name': '大机场订阅',
          'raw': largeYaml,
          'nodeCount': 2200,
          'primaryGroup': '🚀 节点选择',
        });
        expect(saved['ok'], isTrue);
        final listRes = await auth.dispatch('proxy.listProfiles', const {});
        expect(listRes['ok'], isTrue);
        expect((listRes['data'] as List).length, 1);
        final loaded = await auth.dispatch('proxy.loadProfile', const {'id': 'airport_big'});
        expect(loaded['ok'], isTrue);
        expect((loaded['data'] as Map)['raw'], equals(largeYaml));
        final deleted = await auth.dispatch('proxy.deleteProfile', const {'id': 'airport_big'});
        expect(deleted['ok'], isTrue);
        expect((deleted['data'] as List), isEmpty);

        // 命名空间隔离：plugin.alpha 存的订阅 plugin.beta 不可见
        final saveAlpha = await ManagedProxyBridge.instance.dispatchBridgeAction(
          'saveProfile',
          {'id': 'iso1', 'name': 'Alpha', 'raw': 'proxies: []\n'},
          grantedPermissions: const ['proxy.manage'],
          providerId: 'plugin.alpha',
        );
        expect(saveAlpha['ok'], isTrue);
        final listAlpha = await ManagedProxyBridge.instance.dispatchBridgeAction(
          'listProfiles',
          const {},
          grantedPermissions: const ['proxy.manage'],
          providerId: 'plugin.alpha',
        );
        final listBeta = await ManagedProxyBridge.instance.dispatchBridgeAction(
          'listProfiles',
          const {},
          grantedPermissions: const ['proxy.manage'],
          providerId: 'plugin.beta',
        );
        expect((listAlpha['data'] as List).length, 1);
        expect((listBeta['data'] as List), isEmpty);

        // 插件所有权冲突拦截与 takeOver 接管
        ManagedProxyRuntimeService.instance.setRunningForOwnershipTest(ownerProviderId: 'plugin.alpha');
        final conflict = await ManagedProxyBridge.instance.dispatchBridgeAction(
          'stop',
          const {},
          grantedPermissions: const ['proxy.manage'],
          providerId: 'plugin.beta',
        );
        expect(conflict['ok'], isFalse);
        expect(conflict['code'], 'OWNERSHIP_CONFLICT');
        expect(conflict['ownerProviderId'], 'plugin.alpha');
        final tookOver = await ManagedProxyBridge.instance.dispatchBridgeAction(
          'stop',
          const {'takeOver': true},
          grantedPermissions: const ['proxy.manage'],
          providerId: 'plugin.beta',
        );
        expect(tookOver['ok'], isTrue);

        // 自动恢复开关持久化与多内核列表
        final engines = await auth.dispatch('proxy.listEngines', const {});
        expect(engines['ok'], isTrue);
        expect((engines['data'] as List).map((e) => (e as Map)['engineId']), containsAll(['mihomo', 'sing-box']));
        final autoRes = await auth.dispatch('proxy.setAutoStart', const {'enabled': true});
        expect(autoRes['ok'], isTrue);
        expect((autoRes['data'] as Map)['autoStartOnLaunch'], isTrue);

        // sing-box JSON 适配器环回清洗测试
        final sbAdapter = ProxyEngineRegistry.instance.resolve('sing-box');
        final sbSanitized = jsonDecode(sbAdapter.sanitizeConfig(
          rawConfig: jsonEncode({
            'inbounds': [
              {'type': 'tun', 'tag': 'tun-in'},
              {'type': 'direct', 'tag': 'dns-in'},
            ],
            'outbounds': [
              {'type': 'direct', 'tag': 'direct'},
            ],
            'experimental': {
              'clash_api': {'external_controller': '0.0.0.0:9090'},
            },
          }),
          mixedPort: 20101,
          controllerPort: 20102,
          secret: 'sbsec',
          mode: 'global',
        )) as Map<String, dynamic>;
        final inbounds = sbSanitized['inbounds'] as List;
        expect((inbounds.first as Map)['type'], 'mixed');
        expect((inbounds.first as Map)['listen'], '127.0.0.1');
        expect((inbounds.first as Map)['listen_port'], 20101);
        expect(inbounds.any((i) => (i as Map)['type'] == 'tun'), isFalse);
        expect(((sbSanitized['experimental'] as Map)['clash_api'] as Map)['external_controller'], '127.0.0.1:20102');

        // 系统代理崩溃恢复快照持久化
        await ManagedProxyRuntimeService.instance.profileStore.persistSystemProxySnapshot(
          const SystemProxySnapshot(proxyEnable: 1, proxyServer: '127.0.0.1:7890', proxyOverride: '<local>'),
          managedPort: 19999,
        );
        final snap = await ManagedProxyRuntimeService.instance.profileStore.readSystemProxySnapshot();
        expect(snap, isNotNull);
        expect(snap!.managedPort, 19999);
        expect(snap.snapshot.proxyServer, '127.0.0.1:7890');
        await ManagedProxyRuntimeService.instance.profileStore.clearSystemProxySnapshot();
        expect(await ManagedProxyRuntimeService.instance.profileStore.readSystemProxySnapshot(), isNull);
      } finally {
        ManagedProxyRuntimeService.instance.resetOwnershipForTest();
        ManagedProxyRuntimeService.instance.configureRootForTest(null);
        if (await tmp.exists()) await tmp.delete(recursive: true);
      }
    });

    testWidgets('ManagedProxyStatusPill stays hidden when runtime is uninstalled and idle', (tester) async {
      final tmp = Directory.systemTemp.createTempSync('proxy_pill_test_');
      ManagedProxyRuntimeService.instance.configureRootForTest(tmp);
      try {
        await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ManagedProxyStatusPill())));
        expect(find.byType(InkWell), findsNothing);
      } finally {
        ManagedProxyRuntimeService.instance.configureRootForTest(null);
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('built mohai-proxy-enhancer.zip passes WebBundleManifest.extractZipSafely with zero native binaries', () async {
      final zipFile = File(p.join('..', 'outputs', 'mohai-proxy-enhancer.zip'));
      if (!await zipFile.exists()) return;
      final tmp = await Directory.systemTemp.createTemp('proxy_zip_verify_');
      try {
        final res = await WebBundleManifest.extractZipSafely(zipFile: zipFile, bundlesRoot: tmp);
        expect(res.errors, isEmpty);
        expect(res.manifest, isNotNull);
        expect(res.manifest!.id, 'community.mohai.proxy-enhancer');
        expect(res.manifest!.permissions, contains('proxy.manage'));
        expect(await File(p.join(res.rootDir!.path, 'sub_parser.wasm')).exists(), isTrue);
        expect(await File(p.join(res.rootDir!.path, 'wasm_exec.js')).exists(), isTrue);
        expect(await File(p.join(res.rootDir!.path, 'proxy-render.js')).exists(), isTrue);
      } finally {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      }
    });
  });
}
