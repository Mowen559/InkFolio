import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:deepcloud_mobile/core/toolkits/ios_jar_runtime_bridge.dart';
import 'package:deepcloud_mobile/core/toolkits/lan_tvbox_relay_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/platform_capability_matrix.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    IosJarRuntimeBridge.resetForTesting();
  });

  group('IosJarRuntimeBridge (Phase 1 Zero JVM)', () {
    test('未集成预构建符号时 isAvailable / isSupported 返回 false 且不崩溃', () async {
      expect(IosJarRuntimeBridge.isAvailable(), isFalse);
      expect(IosJarRuntimeBridge.isSupported, isFalse);

      final sup = await IosJarRuntimeBridge.checkSupport();
      expect(sup['supported'], isFalse);
      expect(sup['runtime'], 'ios-zero-jvm');
    });

    test('检测到含 Android 原生 .so 的 JAR 时拦截并标记 requiresAndroidNative', () async {
      final tmp = await Directory.systemTemp.createTemp('ios_jar_so_test_');
      try {
        final jarFile = File(p.join(tmp.path, 'native_spider.jar'));
        final archive = Archive()
          ..addFile(ArchiveFile('classes.dex', 4, [0x64, 0x65, 0x78, 0x0a]))
          ..addFile(ArchiveFile('lib/arm64-v8a/libguard.so', 4, [0x7f, 0x45, 0x4c, 0x46]));
        await jarFile.writeAsBytes(ZipEncoder().encode(archive)!);

        var nativeCalled = false;
        IosJarRuntimeBridge.debugAvailabilityOverride = true;
        IosJarRuntimeBridge.debugNativeRequestOverride = (_, __) async {
          nativeCalled = true;
          return '{"ok":true,"data":{}}';
        };

        final out = await IosJarRuntimeBridge.invoke(
          Dio(),
          jarPathOrUrl: jarFile.path,
          className: 'com.github.catvod.spider.Demo',
          method: 'homeContent',
        );
        expect(nativeCalled, isFalse);
        expect(out, isA<Map>());
        expect(out['ok'], isFalse);
        expect(out['supported'], isFalse);
        expect(out['requiresAndroidNative'], isTrue);
        expect(LanTvboxRelayHelper.isEmptyOrUnsupported(out), isTrue);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('纯 Java .class JAR 通过模拟 FFI 回调返回结果，低内存/原生异常可被降级识别', () async {
      final tmp = await Directory.systemTemp.createTemp('ios_jar_pure_test_');
      try {
        final jarFile = File(p.join(tmp.path, 'pure_spider.jar'));
        final archive = Archive()
          ..addFile(ArchiveFile('com/github/catvod/spider/Demo.class', 4, [0xca, 0xfe, 0xba, 0xbe]));
        await jarFile.writeAsBytes(ZipEncoder().encode(archive)!);

        IosJarRuntimeBridge.debugAvailabilityOverride = true;
        IosJarRuntimeBridge.debugNativeRequestOverride = (_, reqJson) async {
          final req = jsonDecode(reqJson) as Map<String, dynamic>;
          expect(req['command'], 'invoke');
          return jsonEncode({'ok': true, 'data': '{"list":[{"vod_name":"测试"}]}'});
        };

        final okOut = await IosJarRuntimeBridge.invoke(
          Dio(),
          jarPathOrUrl: jarFile.path,
          className: 'com.github.catvod.spider.Demo',
          method: 'homeContent',
        );
        expect(okOut['ok'], isTrue);
        expect(okOut['runtime'], 'ios-zero-jvm');
        expect(okOut['data'], contains('测试'));

        IosJarRuntimeBridge.debugNativeRequestOverride = (_, __) async =>
            jsonEncode({'ok': false, 'errorCode': 'low_memory', 'error': 'insufficient address space'});
        final lowMemOut = await IosJarRuntimeBridge.invoke(
          Dio(),
          jarPathOrUrl: jarFile.path,
          className: 'com.github.catvod.spider.Demo',
          method: 'homeContent',
        );
        expect(lowMemOut['ok'], isFalse);
        expect(lowMemOut['errorCode'], 'low_memory');
        expect(LanTvboxRelayHelper.isEmptyOrUnsupported(lowMemOut), isTrue);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('能力矩阵在 iOS 启用 Zero JVM 时将 java_jar_sandbox 升级为 degradedFallback', () {
      const iosEnv = RuntimeEnvReport(
        platform: 'ios',
        checkedAtMs: 1,
        items: [
          RuntimeEnvItem(id: 'java', name: 'Java', category: 'mob', available: false, requiredFor: 'jar'),
        ],
      );
      final withoutJvm = PlatformCapabilityMatrix.buildFromReport(
        platform: 'ios',
        envReport: iosEnv,
        iosZeroJvmAvailable: false,
      );
      expect(withoutJvm.byId('java_jar_sandbox')?.level, CapabilitySupportLevel.lanRelayRequired);

      final withJvm = PlatformCapabilityMatrix.buildFromReport(
        platform: 'ios',
        envReport: iosEnv,
        iosZeroJvmAvailable: true,
      );
      expect(withJvm.byId('java_jar_sandbox')?.level, CapabilitySupportLevel.degradedFallback);
      expect(withJvm.byId('java_jar_sandbox')?.summary, contains('Zero JVM'));
    });
  });
}
