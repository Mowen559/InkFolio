import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/catvod/catvod_host_source.dart';
import 'package:deepcloud_mobile/core/engine/catvod/catvod_ios_jsc_polyfills.dart';
import 'package:deepcloud_mobile/core/engine/catvod/ios_node_host_bridge.dart';
import 'package:deepcloud_mobile/core/toolkits/platform_capability_matrix.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(IosNodeHostBridge.resetForTest);

  group('P0: polywasm 按需检测与 Node Worker 安全契约', () {
    test('detects WebAssembly usage accurately', () {
      expect(CatVodIosJscPolyfills.needsWebAssemblyPolyfill(['const x = 1;']), isFalse);
      expect(CatVodIosJscPolyfills.needsWebAssemblyPolyfill(['WebAssembly.instantiate(buf)']), isTrue);
      expect(CatVodIosJscPolyfills.needsWebAssemblyPolyfill(['fetch("/a/module.wasm")']), isTrue);
    });

    test('CatVodHostSource enforces Worker isolation, allowlist bridge, and polywasm hook', () {
      const src = CatVodHostSource.source;
      expect(src, contains("NODE_PATH: require('path').join(dir, 'data')"));
      expect(src, contains("['toast', 'openInternalWebview']"));
      expect(src, contains('req.headers.origin'));
      expect(src, contains('1048576'));
      expect(src, contains('workerData.polywasmPath'));
      expect(src, contains("typeof globalThis.WebAssembly === 'undefined'"));
      expect(src, contains('worker.terminate()'));
    });

    test('polywasm asset and MIT LICENSE exist', () {
      expect(File('assets/shims/polywasm/polywasm.js').existsSync(), isTrue);
      expect(File('assets/shims/polywasm/LICENSE.md').existsSync(), isTrue);
    });
  });

  group('P2: 可选 NodeMobile 动态探针与真实能力矩阵', () {
    test('IosNodeHostBridge defaults to unavailable when symbols missing', () async {
      IosNodeHostBridge.debugIsIosOverride = true;
      IosNodeHostBridge.debugInvokeOverride = (method, args) async => {'available': false};
      expect(await IosNodeHostBridge.isAvailable(refresh: true), isFalse);

      IosNodeHostBridge.debugInvokeOverride = (method, args) async => {'available': true};
      expect(await IosNodeHostBridge.isAvailable(refresh: true), isTrue);
    });

    test('PlatformCapabilityMatrix reflects default lightweight vs self-signed NodeMobile build', () {
      const env = RuntimeEnvReport(
        platform: 'ios',
        checkedAtMs: 1,
        items: [
          RuntimeEnvItem(id: 'python', name: 'Python', category: 'mob', available: false, requiredFor: 'py'),
          RuntimeEnvItem(id: 'node', name: 'Node', category: 'mob', available: false, requiredFor: 'cat'),
          RuntimeEnvItem(id: 'java', name: 'Java', category: 'mob', available: false, requiredFor: 'jar'),
          RuntimeEnvItem(id: 'magnet', name: 'Magnet', category: 'mob', available: false, requiredFor: 'bt'),
        ],
      );

      final lightBuild = PlatformCapabilityMatrix.buildFromReport(
        platform: 'ios',
        envReport: env,
        iosNodeAvailable: false,
      );
      expect(lightBuild.byId('node_extension')?.level, CapabilitySupportLevel.lanRelayRequired);

      final fullSelfSigned = PlatformCapabilityMatrix.buildFromReport(
        platform: 'ios',
        envReport: env,
        iosNodeAvailable: true,
        iosZeroJvmAvailable: true,
      );
      expect(fullSelfSigned.byId('node_extension')?.level, CapabilitySupportLevel.native);
      expect(fullSelfSigned.byId('java_jar_sandbox')?.level, CapabilitySupportLevel.degradedFallback);
    });
  });
}
