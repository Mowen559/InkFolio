import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:deepcloud_mobile/core/engine/python/python_executable_resolver.dart';
import 'package:deepcloud_mobile/core/player/magnet/drivers/http_daemon_driver.dart';
import 'package:deepcloud_mobile/core/player/magnet/magnet_manager.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_toolkit_catalog_router.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_detector_service.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_installer_service.dart';
import 'package:deepcloud_mobile/core/workbench/code_environment_config.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_freeform_lists_and_bars.dart';

class _MockPlainAdapter implements HttpClientAdapter {
  final String text;
  _MockPlainAdapter(this.text);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(text, 200);
  }
}

class _MockZipAdapter implements HttpClientAdapter {
  final Uint8List zipBytes;
  _MockZipAdapter(this.zipBytes);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromBytes(zipBytes, 200);
  }
}

Uint8List _buildZipBytes(String entryName, List<int> content) {
  final archive = Archive()..addFile(ArchiveFile(entryName, content.length, content));
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

void main() {
  group('RuntimeEnvDetectorService 轻量化多环境与磁力探测及沙箱安装测试', () {
    test('桌面端优先复用自定义路径并精确探测 Python 依赖、Node >= 18 与 Java/javac', () async {
      const cfg = CodeEnvironmentConfig(
        pythonPath: r'C:\Custom\python.exe',
        nodePath: r'C:\Custom\node.exe',
        javaPath: r'C:\Custom\java.exe',
        javacPath: r'C:\Custom\javac.exe',
      );
      final report = await RuntimeEnvDetectorService.probeAll(
        configOverride: cfg,
        platformOverride: 'windows',
        magnetHealthChecker: (_) async => false,
        commandRunner: (bin, args, _) async {
          if (bin == r'C:\Custom\python.exe') {
            return (
              exitCode: 0,
              stdout: jsonEncode({
                'exe': bin,
                'ver': '3.12.4',
                'missing': ['lxml'],
              }),
              stderr: '',
            );
          }
          if (bin == r'C:\Custom\node.exe') {
            return (exitCode: 0, stdout: 'v20.11.0\n', stderr: '');
          }
          if (bin == r'C:\Custom\java.exe') {
            return (exitCode: 0, stdout: '', stderr: 'openjdk version "21.0.3"');
          }
          if (bin == r'C:\Custom\javac.exe') {
            return (exitCode: 0, stdout: 'javac 21.0.3', stderr: '');
          }
          return (exitCode: 1, stdout: '', stderr: 'not found');
        },
      );

      expect(report.byId('quickjs')?.available, isTrue);
      expect(report.byId('quickjs')?.name, isNot(contains('QuickJS')));
      expect(report.byId('quickjs')?.binaryPath, isNot(contains('flutter_js')));

      final py = report.byId('python')!;
      expect(py.available, isTrue);
      expect(py.binaryPath, r'C:\Custom\python.exe');
      expect(py.version, 'Python 3.12.4');
      expect(py.missingItems, ['lxml']);
      expect(py.installedItems, containsAll(['requests(HTTP请求)', 'bs4(HTML解析)', 'pycryptodome(加解密)']));
      expect(py.toJson()['installedText'], contains('requests(HTTP请求)'));
      expect(py.capabilitySummary, contains('桌面端'));

      final node = report.byId('node')!;
      expect(node.available, isTrue);
      expect(node.version, 'v20.11.0');

      final java = report.byId('java')!;
      expect(java.available, isTrue);
      expect(java.missingItems, isEmpty);
      expect(java.note, contains('JDK 就绪'));
    });

    test('Node 版本低于 18 且缺少 Java 时给出明确升级与缺失提示', () async {
      final report = await RuntimeEnvDetectorService.probeAll(
        configOverride: const CodeEnvironmentConfig(nodePath: 'old-node', javaPath: 'missing-java', javacPath: 'missing-javac'),
        platformOverride: 'windows',
        magnetHealthChecker: (_) async => false,
        commandRunner: (bin, args, _) async {
          if (bin == 'old-node') return (exitCode: 0, stdout: 'v16.20.2', stderr: '');
          return (exitCode: 1, stdout: '', stderr: 'not found');
        },
      );

      final node = report.byId('node')!;
      expect(node.available, isFalse);
      expect(node.note, contains('Node 18+'));

      final java = report.byId('java')!;
      expect(java.available, isFalse);
      expect(java.missingItems, containsAll(['java', 'javac']));
      expect(java.note, contains('JDK'));
      expect(java.note, isNot(contains('墨海不内置')));
    });

    test('Android 端如实上报 Jar 原生通道且不暴露内部技术栈实现词', () async {
      final report = await RuntimeEnvDetectorService.probeAll(
        configOverride: const CodeEnvironmentConfig(),
        platformOverride: 'android',
        jarChecker: () async => const {'supported': true, 'platform': 'android', 'sdkInt': 34},
        magnetHealthChecker: (_) async => false,
        thunderChecker: () async => false,
      );

      expect(report.byId('node')?.available, isFalse);
      expect(report.byId('node')?.capabilitySummary, contains('Android 端'));
      expect(report.byId('java')?.available, isTrue);
      expect(report.byId('java')?.version, 'SDK 34');
      expect(report.byId('java')?.binaryPath, isNot(contains('Dalvik')));
      expect(report.byId('python')?.available, isTrue);
      expect(report.byId('python')?.installedItems, isNotEmpty);
      expect(report.byId('python')?.capabilitySummary, contains('Android 端'));
      expect(report.byId('python')?.binaryPath, isEmpty);
      expect(report.byId('python')?.note, isNot(contains('CPython')));
    });

    test('probeMagnet 正确探测 Android 原生通道、HTTP 守护进程与本地安装文件', () async {
      final androidThunder = await RuntimeEnvDetectorService.probeMagnet(
        config: const CodeEnvironmentConfig(),
        platformOverride: 'android',
        thunderChecker: () async => true,
        healthChecker: (_) async => false,
      );
      expect(androidThunder.id, 'magnet');
      expect(androidThunder.available, isTrue);
      expect(androidThunder.version, contains('迅雷引擎'));
      expect(androidThunder.extras['isAndroid'], isTrue);
      expect(androidThunder.extras['thunderAvailable'], isTrue);

      final desktopOnline = await RuntimeEnvDetectorService.probeMagnet(
        config: const CodeEnvironmentConfig(magnetEndpoint: 'http://192.168.1.99:3030'),
        platformOverride: 'windows',
        healthChecker: (ep) async => ep == 'http://192.168.1.99:3030',
      );
      expect(desktopOnline.available, isTrue);
      expect(desktopOnline.binaryPath, 'http://192.168.1.99:3030');
      expect(desktopOnline.version, 'HTTP 在线');
      expect(desktopOnline.extras['isAndroid'], isFalse);
      expect(desktopOnline.extras['openBtAvailable'], isTrue);

      final tempDir = Directory.systemTemp.createTempSync('dc_magnet_bin_');
      try {
        final fakeBin = File(p.join(tempDir.path, 'torrest.exe'))..writeAsBytesSync([1, 2, 3]);
        final desktopLocalBin = await RuntimeEnvDetectorService.probeMagnet(
          config: CodeEnvironmentConfig(magnetPath: fakeBin.path),
          platformOverride: 'windows',
          healthChecker: (_) async => false,
        );
        expect(desktopLocalBin.available, isTrue);
        expect(desktopLocalBin.binaryPath, fakeBin.path);
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('RuntimeEnvInstallerService 支持空 URL 拒绝、ZIP 下载解压安装及从本地文件导入', () async {
      final tempDir = Directory.systemTemp.createTempSync('dc_env_install_');
      try {
        final emptyRes = await RuntimeEnvInstallerService.downloadAndInstall(
          runtimeId: 'node',
          url: '',
          sandboxRootOverride: tempDir,
        );
        expect(emptyRes['ok'], isFalse);

        final nodeZip = _buildZipBytes('arm64-v8a/libnode.so', [0x7F, 0x45, 0x4C, 0x46]);
        final dio = Dio(BaseOptions(receiveTimeout: const Duration(milliseconds: 50)))..httpClientAdapter = _MockZipAdapter(nodeZip);
        final phases = <String>[];
        void listener() {
          final pVal = RuntimeEnvInstallerService.progressNotifier.value;
          if (pVal != null) phases.add(pVal.phase);
        }
        RuntimeEnvInstallerService.progressNotifier.addListener(listener);
        final dlRes = await RuntimeEnvInstallerService.downloadAndInstall(
          runtimeId: 'node',
          url: 'https://mirror.example/nodejs-mobile-android.zip',
          dio: dio,
          sandboxRootOverride: tempDir,
        );
        RuntimeEnvInstallerService.progressNotifier.removeListener(listener);
        expect(RuntimeEnvInstallerService.progressNotifier.value, isNull);
        expect(phases, containsAll(['正在连接', '正在解压安装']));
        expect(dlRes['ok'], isTrue);
        final installedNode = '${dlRes['installedPath']}';
        expect(p.basename(installedNode), 'libnode.so');
        expect(File(installedNode).existsSync(), isTrue);

        // 验证 Android 下如果外部已写入 nodePath 到沙箱磁盘，probeNode 识别为就绪
        final androidProbed = await RuntimeEnvDetectorService.probeNode(
          config: CodeEnvironmentConfig(nodePath: installedNode),
          platformOverride: 'android',
        );
        expect(androidProbed.available, isTrue);
        expect(androidProbed.binaryPath, installedNode);

        // 从本地压缩包导入 magnet 二进制
        final localZipFile = File(p.join(tempDir.path, 'torrest-win.zip'))
          ..writeAsBytesSync(_buildZipBytes('bin/torrest.exe', [0x4D, 0x5A]));
        final pickRes = await RuntimeEnvInstallerService.installFromFile(
          runtimeId: 'magnet',
          filePickerOverride: () async => localZipFile.path,
          sandboxRootOverride: tempDir,
        );
        expect(pickRes['ok'], isTrue);
        expect(p.basename('${pickRes['installedPath']}'), 'torrest.exe');
        expect(File('${pickRes['installedPath']}').existsSync(), isTrue);

        // 配置 magnetEndpoint 同步刷新 HttpDaemonEngineDriver
        final cfgRes = await RuntimeEnvInstallerService.setConfig(
          runtimeId: 'magnet',
          endpoint: 'http://192.168.1.50:3030/',
        );
        expect(cfgRes['ok'], isTrue);
        final drivers = MagnetStreamingManager.instance.registeredDrivers.whereType<HttpDaemonEngineDriver>();
        expect(drivers, isNotEmpty);
        expect(drivers.first.baseUrl, 'http://192.168.1.50:3030');

        // 通过 pip 下载缺失 Python 依赖库（含 bs4 -> beautifulsoup4 别名映射与镜像参数）
        List<String>? capturedArgs;
        final pipRes = await RuntimeEnvInstallerService.installPythonDeps(
          probedOverride: const RuntimeEnvItem(
            id: 'python',
            name: 'Python 运行时',
            category: '外部按需依赖',
            available: true,
            requiredFor: 'TVBox .py 爬虫',
            binaryPath: r'C:\Custom\python.exe',
            missingItems: ['bs4', 'lxml'],
          ),
          indexUrl: 'https://pypi.tuna.tsinghua.edu.cn/simple',
          commandRunnerOverride: (bin, args, _) async {
            capturedArgs = args;
            return (exitCode: 0, stdout: 'Successfully installed beautifulsoup4 lxml', stderr: '');
          },
        );
        expect(pipRes['ok'], isTrue);
        expect(capturedArgs, ['-m', 'pip', 'install', '--upgrade', 'beautifulsoup4', 'lxml', '-i', 'https://pypi.tuna.tsinghua.edu.cn/simple']);

        // updateTrackers 订阅拉取与去重计入
        final trackerDio = Dio()
          ..httpClientAdapter = _MockPlainAdapter(
            '# best trackers\nudp://tracker.example:6969/announce\nhttps://tracker2.example/announce\nudp://tracker.example:6969/announce\n',
          );
        final trkRes = await RuntimeEnvInstallerService.updateTrackers(
          url: 'https://mirror.example/trackers_best.txt',
          dio: trackerDio,
          sandboxRootOverride: tempDir,
        );
        expect(trkRes['ok'], isTrue);
        expect(trkRes['count'], 2);
        expect(File(p.join(tempDir.path, 'runtimes', 'magnet', 'trackers.txt')).existsSync(), isTrue);

        // seedTrackers writes default trackers when missing and updates when trackerCount == 0
        final seedDir = Directory(p.join(tempDir.path, 'seed_test'));
        final seeded = await RuntimeEnvInstallerService.seedTrackers(
          trackers: ['udp://tracker.opentrackr.org:1337/announce', 'https://cf.trackerslist.com/best.txt'],
          sandboxRootOverride: seedDir,
        );
        expect(seeded['ok'], isTrue);
        expect(seeded['count'], 2);
        expect(File(p.join(seedDir.path, 'runtimes', 'magnet', 'trackers.txt')).existsSync(), isTrue);

        // getTrackers reads current list and saveTrackers edits/dedupes cleanly
        final readBack = await RuntimeEnvInstallerService.getTrackers(sandboxRootOverride: seedDir);
        expect(readBack['count'], 2);
        expect('${readBack['text']}', contains('udp://tracker.opentrackr.org:1337/announce'));

        final edited = await RuntimeEnvInstallerService.saveTrackers(
          rawText: '# edited\nudp://tracker.opentrackr.org:1337/announce\nhttps://custom.example:443/announce\nnot-a-tracker\nudp://tracker.opentrackr.org:1337/announce\n',
          sandboxRootOverride: seedDir,
        );
        expect(edited['ok'], isTrue);
        expect(edited['count'], 2);
        expect('${edited['text']}', contains('https://custom.example:443/announce'));
        expect('${edited['text']}', isNot(contains('not-a-tracker')));
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });

    testWidgets('DslListRow 在窄屏下截断超长 trailing 且匹配 progressKey 时就地展示百分比与进度条', (tester) async {
      RuntimeEnvInstallerService.progressNotifier.value = null;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 340,
              child: Column(
                children: [
                  DslListRow(
                    node: DeepNodeDefinition.fromJson(const {'id': 'r1', 'type': 'ListRow'}),
                    props: const {
                      'icon': 'layers',
                      'iconColor': 'amber',
                      'title': 'Java / Android Jar',
                      'trailing': 'java version "21.0.1" 2023-10-17 LTS · javac: javac 21.0.1',
                    },
                    onTrigger: (_, {event, index, item}) {},
                  ),
                  DslListRow(
                    node: DeepNodeDefinition.fromJson(const {'id': 'r2', 'type': 'ListRow'}),
                    props: const {
                      'icon': 'download',
                      'iconColor': 'blue',
                      'title': '下载并安装',
                      'subtitle': 'torrest.zip',
                      'progressKey': 'magnet',
                    },
                    onTrigger: (_, {event, index, item}) {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(LinearProgressIndicator), findsNothing);

      RuntimeEnvInstallerService.progressNotifier.value = const RuntimeDownloadProgress(
        runtimeId: 'magnet',
        label: 'torrest.zip',
        receivedBytes: 5 * 1024 * 1024,
        totalBytes: 10 * 1024 * 1024,
      );
      await tester.pump();
      expect(find.text('50%'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      RuntimeEnvInstallerService.progressNotifier.value = null;
    });

    test('PythonExecutableResolver 优先置顶自定义路径 & DslToolkitCatalogRouter 支持 envDetector/probeMagnet', () async {
      PythonExecutableResolver.resetCacheForTest();
      PythonExecutableResolver.setCustomPythonPath(r'D:\MyCustomPy\python.exe');
      final candidates = PythonExecutableResolver.resolveOrderedCandidatesSync();
      expect(candidates.first, r'D:\MyCustomPy\python.exe');
      PythonExecutableResolver.resetCacheForTest();

      final routedJava = await DslToolkitCatalogRouter.queryToolkit(
        {'toolkit': 'envDetector', 'action': 'probeJava'},
        Dio(),
      );
      expect(routedJava, isA<Map<String, dynamic>>());
      expect((routedJava as Map)['id'], 'java');

      final routedMagnet = await DslToolkitCatalogRouter.queryToolkit(
        {'toolkit': 'envDetector', 'action': 'probeMagnet'},
        Dio(),
      );
      expect(routedMagnet, isA<Map<String, dynamic>>());
      expect((routedMagnet as Map)['id'], 'magnet');
    });

    test('环境检测 UI 与磁力项完全托管于外部 toolkit-env-detector 规则且零硬编码内置网址', () {
      final rootDir = Directory.current.path.endsWith('deepcloud-client')
          ? Directory.current.parent.path
          : Directory.current.path;
      final envRule = File(p.join(rootDir, 'deepcloud-rules', 'rules', 'tool', 'toolkit-env-detector', 'rule.json'));
      final shellRule = File(p.join(rootDir, 'deepcloud-rules', 'rules', 'tool', 'biecuile-shell-template', 'rule.json'));
      final sheetFile = File(p.join(rootDir, 'deepcloud-client', 'lib', 'presentation', 'toolkits', 'env_detector_sheet.dart'));

      expect(sheetFile.existsSync(), isFalse);
      final envJson = jsonDecode(envRule.readAsStringSync()) as Map<String, dynamic>;
      expect((envJson['pages'] as Map).containsKey('home'), isTrue);
      expect((envJson['pages'] as Map).containsKey('detail'), isTrue);
      expect(envRule.readAsStringSync(), contains('env_row_magnet'));
      expect(shellRule.readAsStringSync(), contains(r'${state.capabilityStatus.hasEnvDetector}'));
    });
  });
}
