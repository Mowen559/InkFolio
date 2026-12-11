import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:deepcloud_mobile/core/engine/catvod/catvod_android_node_bridge.dart';
import 'package:deepcloud_mobile/core/engine/catvod/catvod_node_host_client.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_detector_service.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_installer_service.dart';
import 'package:deepcloud_mobile/core/workbench/code_environment_config.dart';

class _MultiAbiZipAdapter implements HttpClientAdapter {
  final Uint8List bytes;
  _MultiAbiZipAdapter(this.bytes);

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

Uint8List _buildMultiAbiNodeZip() {
  final archive = Archive()
    ..addFile(ArchiveFile('nodejs-mobile-v18.20.4-android/bin/armeabi-v7a/libnode.so', 4, [1, 2, 3, 4]))
    ..addFile(ArchiveFile('nodejs-mobile-v18.20.4-android/bin/arm64-v8a/libnode.so', 4, [0x7F, 0x45, 0x4C, 0x46]))
    ..addFile(ArchiveFile('nodejs-mobile-v18.20.4-android/bin/x86/libnode.so', 4, [5, 6, 7, 8]))
    ..addFile(ArchiveFile('nodejs-mobile-v18.20.4-android/include/node/node.h', 12, utf8.encode('int x = 1;\n')));
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

void main() {
  tearDown(() async {
    CatVodAndroidNodeBridge.debugProbeOverride = null;
    CatVodAndroidNodeBridge.debugStartHostOverride = null;
    CatVodNodeHostClient.instance.debugIsAndroidOverride = null;
    CatVodNodeHostClient.instance.debugWorkingDirOverride = null;
    await CatVodNodeHostClient.instance.debugResetForTest();
  });

  test('nodejs-mobile 多架构 ZIP 按当前 ABI 精确提取 arm64-v8a 并跳过冗余 ABI 与头文件', () async {
    final tempDir = Directory.systemTemp.createTempSync('dc_node_abi_');
    try {
      final dio = Dio()..httpClientAdapter = _MultiAbiZipAdapter(_buildMultiAbiNodeZip());
      final res = await RuntimeEnvInstallerService.downloadAndInstall(
        runtimeId: 'node',
        url: 'https://github.com/nodejs-mobile/nodejs-mobile/releases/download/v18.20.4/nodejs-mobile-v18.20.4-android.zip',
        dio: dio,
        sandboxRootOverride: tempDir,
        targetAbiOverride: 'arm64-v8a',
      );
      expect(res['ok'], isTrue);
      final installedPath = '${res['installedPath']}'.replaceAll('\\', '/');
      expect(installedPath, endsWith('/arm64-v8a/libnode.so'));
      expect(File('${res['installedPath']}').existsSync(), isTrue);

      final nodeRoot = p.join(tempDir.path, 'runtimes', 'node', 'nodejs-mobile-v18.20.4-android');
      expect(File(p.join(nodeRoot, 'bin', 'armeabi-v7a', 'libnode.so')).existsSync(), isFalse);
      expect(File(p.join(nodeRoot, 'bin', 'x86', 'libnode.so')).existsSync(), isFalse);
      expect(File(p.join(nodeRoot, 'include', 'node', 'node.h')).existsSync(), isFalse);
    } finally {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('probeNode 区分 Android 原生可加载与 Android 10+ SELinux W^X 拒绝', () async {
    final tempDir = Directory.systemTemp.createTempSync('dc_node_probe_');
    try {
      final sandboxLib = File(p.join(tempDir.path, 'libnode.so'))..writeAsBytesSync([0x7F, 0x45, 0x4C, 0x46]);

      final wxItem = await RuntimeEnvDetectorService.probeNode(
        config: CodeEnvironmentConfig(nodePath: sandboxLib.path),
        platformOverride: 'android',
        androidNodeChecker: (_) async => {
          'ok': false,
          'loadable': false,
          'source': 'sandbox',
          'path': sandboxLib.path,
          'primaryAbi': 'arm64-v8a',
          'sdkInt': 34,
          'isSelinuxWxDenied': true,
          'error': 'dlopen failed: couldn\'t map "libnode.so" segment 0: Permission denied',
        },
      );
      expect(wxItem.available, isFalse);
      expect(wxItem.note, contains('W^X'));
      expect(wxItem.capabilitySummary, contains('jniLibs'));

      final readyItem = await RuntimeEnvDetectorService.probeNode(
        config: const CodeEnvironmentConfig(),
        platformOverride: 'android',
        androidNodeChecker: (_) async => {
          'ok': true,
          'loadable': true,
          'source': 'apk_jniLibs',
          'path': '/data/app/lib/arm64/libnode.so',
          'primaryAbi': 'arm64-v8a',
          'sdkInt': 34,
          'isSelinuxWxDenied': false,
        },
      );
      expect(readyItem.available, isTrue);
      expect(readyItem.binaryPath, '/data/app/lib/arm64/libnode.so');
      expect(readyItem.version, contains('arm64-v8a'));
    } finally {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('CatVodNodeHostClient 在 Android 端使用 watch=none 启动并用 /ping 就绪、dispose 仅 /unload', () async {
    final tempDir = Directory.systemTemp.createTempSync('dc_catvod_and_');
    final sourceDir = Directory(p.join(tempDir.path, 'demo_cat'))..createSync(recursive: true);
    File(p.join(sourceDir.path, 'index.js')).writeAsStringSync('module.exports = { start: () => {} };');

    HttpServer? workerSrv;
    HttpServer? ctrlSrv;
    List<String>? capturedArgs;
    final unloadedIds = <String>[];

    try {
      workerSrv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      workerSrv.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'class': [{'type_id': '1', 'type_name': '电影'}], 'list': []}));
        await req.response.close();
      });

      CatVodNodeHostClient.instance.debugIsAndroidOverride = true;
      CatVodNodeHostClient.instance.debugWorkingDirOverride = tempDir.path;

      // 1. 验证 W^X 拒绝时 loadSource 透传精确诊断
      CatVodAndroidNodeBridge.debugProbeOverride = (_) async => {
            'ok': false,
            'loadable': false,
            'source': 'sandbox',
            'path': '/data/user/0/pkg/libnode.so',
            'sdkInt': 34,
            'isSelinuxWxDenied': true,
          };
      final blocked = await CatVodNodeHostClient.instance.loadSource('s1', sourceDir.path, Dio());
      expect(blocked.port, isNull);
      expect(blocked.error, contains('W^X'));

      // 2. 验证 Android 原生宿主启动（watch='none'）、/ping 握手、阶段调用及 dispose 保留控制端仅 /unload
      await CatVodNodeHostClient.instance.debugResetForTest();
      CatVodAndroidNodeBridge.debugProbeOverride = (_) async => {
            'ok': true,
            'loadable': true,
            'source': 'apk_jniLibs',
            'path': '/data/app/lib/arm64/libnode.so',
          };
      CatVodAndroidNodeBridge.debugStartHostOverride = (path, args) async {
        capturedArgs = args;
        final ctrlPort = int.parse(args[2]);
        final tok = args[3];
        ctrlSrv = await HttpServer.bind(InternetAddress.loopbackIPv4, ctrlPort);
        ctrlSrv!.listen((req) async {
          if (req.headers.value('x-token') != tok) {
            req.response.statusCode = 403;
            await req.response.close();
            return;
          }
          final body = await utf8.decoder.bind(req).join();
          req.response.headers.contentType = ContentType.json;
          if (req.uri.path == '/ping') {
            req.response.write(jsonEncode({'ok': true, 'node': 'v18.20.4'}));
          } else if (req.uri.path == '/load') {
            req.response.write(jsonEncode({'port': workerSrv!.port}));
          } else if (req.uri.path == '/unload') {
            final map = jsonDecode(body) as Map;
            unloadedIds.add('${map['id']}');
            req.response.write(jsonEncode({'ok': true}));
          } else {
            req.response.statusCode = 404;
          }
          await req.response.close();
        });
        return {'ok': true, 'started': true};
      };

      expect(CatVodNodeHostClient.instance.isSupportedPlatform, isTrue);
      final res = await CatVodNodeHostClient.instance.callStage('s1', sourceDir.path, stage: 'home', dio: Dio());
      expect(capturedArgs, isNotNull);
      expect(capturedArgs!.length, 7);
      expect(capturedArgs![0], 'node');
      expect(capturedArgs![5], 'none');
      expect((res as Map)['class'], isNotEmpty);

      await CatVodNodeHostClient.instance.dispose();
      expect(unloadedIds, isNotEmpty);
    } finally {
      await ctrlSrv?.close(force: true);
      await workerSrv?.close(force: true);
      tempDir.deleteSync(recursive: true);
    }
  });

  test('probeNode 兼容标准 nodejs-mobile _ZN4node5StartEiPPc 符号并精准提示 undefined symbol', () async {
    final cppReady = await RuntimeEnvDetectorService.probeNode(
      config: const CodeEnvironmentConfig(),
      platformOverride: 'android',
      androidNodeChecker: (_) async => {
        'ok': true,
        'loadable': true,
        'source': 'sandbox',
        'symbol': '_ZN4node5StartEiPPc',
        'path': '/data/user/0/pkg/files/libnode.so',
        'primaryAbi': 'arm64-v8a',
        'sdkInt': 34,
        'isSelinuxWxDenied': false,
      },
    );
    expect(cppReady.available, isTrue);
    expect(cppReady.note, contains('_ZN4node5StartEiPPc'));

    final missingSym = await RuntimeEnvDetectorService.probeNode(
      config: const CodeEnvironmentConfig(nodePath: '/data/user/0/pkg/files/libnode.so'),
      platformOverride: 'android',
      androidNodeChecker: (_) async => {
        'ok': false,
        'loadable': false,
        'source': 'sandbox',
        'path': '/data/user/0/pkg/files/libnode.so',
        'primaryAbi': 'arm64-v8a',
        'sdkInt': 34,
        'isSelinuxWxDenied': false,
        'error': 'undefined symbol: node_start',
      },
    );
    expect(missingSym.available, isFalse);
    expect(missingSym.note, contains('nodejs-mobile'));
  });
}
