import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_detector_service.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_installer_service.dart';
import 'package:deepcloud_mobile/core/workbench/code_environment_config.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_preview_page.dart';

class _BytesAdapter implements HttpClientAdapter {
  final Uint8List bytes;
  _BytesAdapter(this.bytes);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromBytes(bytes, 200);
  }
}

Uint8List _buildTarGzBytes(String entryName, List<int> content) {
  final tarArchive = Archive()..addFile(ArchiveFile(entryName, content.length, content));
  final tarBytes = TarEncoder().encode(tarArchive);
  return Uint8List.fromList(GZipEncoder().encode(tarBytes)!);
}

void main() {
  test('envDetector 只读探针免 CAPABILITY_DENIED 阻断，安装变更动作仍受 host 权限门禁保护', () async {
    final policy = DslCapabilityPolicy();
    for (final action in ['probeAll', 'probePython', 'probeNode', 'probeJava', 'probeJar', 'probeMagnet', 'probeRuntime', 'getTrackers']) {
      await policy.run(
        'toolkit-env-detector',
        () => DslCapabilityPolicy.requireStep({
          'op': 'hostQuery',
          'target': 'toolkit',
          'toolkit': 'envDetector',
          'action': action,
        }),
      );
    }

    await expectLater(
      policy.run(
        'toolkit-env-detector',
        () => DslCapabilityPolicy.requireStep({
          'op': 'hostQuery',
          'target': 'toolkit',
          'toolkit': 'envDetector',
          'action': 'downloadAndInstall',
        }),
      ),
      throwsA(predicate((e) => e.toString().contains('CAPABILITY_DENIED: host'))),
    );
  });

  test('打包与认证服务默认指向远端云服务 http://192.144.145.23:8080', () {
    expect(CloudAuthService.defaultCloudServerUrl, 'http://192.144.145.23:8080');
    expect(CloudAuthService.instance.serverBaseUrl, 'http://192.144.145.23:8080');

    final rootDir = Directory.current.path.endsWith('deepcloud-client')
        ? Directory.current.path
        : p.join(Directory.current.path, 'deepcloud-client');
    for (final script in ['build-apk.ps1', 'build-windows-exe.ps1', 'build-windows-msix.ps1']) {
      final content = File(p.join(rootDir, 'scripts', script)).readAsStringSync();
      expect(content, contains('http://192.144.145.23:8080'), reason: '$script 应配置默认远端服务地址');
      expect(content, contains('DEEPCLOUD_SERVER_URL='), reason: '$script 应透传 --dart-define=DEEPCLOUD_SERVER_URL');
    }
  });

  test('HarmonyOS (ohos) 与 iOS 严格隔离 Android/桌面探针，iOS Python 实测 bundle 状态', () async {
    var shellCalled = false;
    final ohosReport = await RuntimeEnvDetectorService.probeAll(
      configOverride: const CodeEnvironmentConfig(),
      platformOverride: 'ohos',
      magnetHealthChecker: (_) async => false,
      commandRunner: (_, __, ___) async {
        shellCalled = true;
        return (exitCode: 1, stdout: '', stderr: '');
      },
    );
    expect(shellCalled, isFalse);
    expect(RuntimeEnvItem.formatPlatformLabel('ohos'), 'HarmonyOS 鸿蒙端');
    for (final id in ['python', 'node', 'java', 'magnet']) {
      final item = ohosReport.byId(id)!;
      expect(item.available, isFalse);
      expect(item.canDownloadLocal, isFalse);
      expect(item.capabilitySummary, isNot(contains('Android')));
      expect(item.capabilitySummary, isNot(contains('nodejs-mobile')));
    }

    final iosMissingPy = await RuntimeEnvDetectorService.probeAll(
      configOverride: const CodeEnvironmentConfig(),
      platformOverride: 'ios',
      iosPythonChecker: () async => false,
      magnetHealthChecker: (_) async => true,
    );
    expect(iosMissingPy.byId('python')!.available, isFalse);
    expect(iosMissingPy.byId('python')!.missingItems, contains('python.bundle'));
    expect(iosMissingPy.byId('node')!.available, isFalse);
    expect(iosMissingPy.byId('node')!.canDownloadLocal, isFalse);
    expect(iosMissingPy.byId('node')!.capabilitySummary, isNot(contains('nodejs-mobile')));
    expect(iosMissingPy.byId('magnet')!.available, isTrue);
    expect(iosMissingPy.byId('magnet')!.canDownloadLocal, isFalse);

    final iosReadyPy = await RuntimeEnvDetectorService.probePython(
      config: const CodeEnvironmentConfig(),
      platformOverride: 'ios',
      iosPythonChecker: () async => true,
    );
    expect(iosReadyPy.available, isTrue);
  });

  test('macOS 支持 .tar.gz 解压定位 bin/node 且提示语不含 node.exe', () async {
    final tempDir = Directory.systemTemp.createTempSync('dc_macos_tgz_');
    try {
      final dio = Dio()
        ..httpClientAdapter = _BytesAdapter(_buildTarGzBytes('node-v20.18.1-darwin-arm64/bin/node', [1, 2, 3, 4]));
      final res = await RuntimeEnvInstallerService.downloadAndInstall(
        runtimeId: 'node',
        url: 'https://mirror.example/node-v20.18.1-darwin-arm64.tar.gz',
        dio: dio,
        sandboxRootOverride: tempDir,
        targetAbiOverride: 'darwin-arm64',
      );
      expect(res['ok'], isTrue);
      final installed = '${res['installedPath']}'.replaceAll('\\', '/');
      expect(installed, endsWith('node-v20.18.1-darwin-arm64/bin/node'));
      expect(File('${res['installedPath']}').existsSync(), isTrue);

      final macNodeMissing = await RuntimeEnvDetectorService.probeNode(
        config: const CodeEnvironmentConfig(),
        platformOverride: 'macos',
        commandRunner: (_, __, ___) async => (exitCode: 1, stdout: '', stderr: ''),
      );
      expect(macNodeMissing.available, isFalse);
      expect(macNodeMissing.capabilitySummary, isNot(contains('node.exe')));
    } finally {
      tempDir.deleteSync(recursive: true);
    }
  });

  testWidgets('DslEmbeddedPortalView 加载环境检测只读管线不触发 CAPABILITY_DENIED: host', (tester) async {
    final pkgJson = jsonEncode({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'toolkit-env-detector', 'name': '运行环境检测', 'version': 9, 'entryPage': 'home'},
      'pipelines': {
        'probeJava': {
          'steps': [
            {'op': 'hostQuery', 'target': 'toolkit', 'toolkit': 'envDetector', 'action': 'probeJava'},
          ],
        },
      },
      'pages': {
        'home': {
          'title': '环境检测',
          'state': {
            'java': {'statusLabel': '检测中...'},
          },
          'onLoad': [
            {'type': 'fetchPipeline', 'pipeline': 'probeJava', 'assignTo': 'state.java'},
          ],
          'root': {
            'id': 'root',
            'type': 'Column',
            'children': [
              {'id': 'row', 'type': 'Text', 'props': {'text': r'${state.java.statusLabel}'}},
            ],
          },
        },
      },
    });

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DslEmbeddedPortalView(sourceJson: pkgJson))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.textContaining('CAPABILITY_DENIED'), findsNothing);
  });
}
