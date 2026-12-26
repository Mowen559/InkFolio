import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:deepcloud_mobile/core/player/local_media_proxy_service.dart';
import 'package:deepcloud_mobile/core/player/magnet/magnet_uri_normalizer.dart';
import 'package:deepcloud_mobile/core/player/player_recovery_coordinator.dart';
import 'package:deepcloud_mobile/core/player/thunder_service.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_detector_service.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_uninstaller.dart';
import 'package:deepcloud_mobile/core/workbench/code_environment_config.dart';

class _FailingMagnetDriver implements MagnetStreamingEngineDriver {
  @override
  String get id => 'thunder_mock';
  @override
  String get name => 'Failing Thunder';
  @override
  String get description => 'Simulates timed-out thunder parse';
  @override
  bool get isSupported => true;
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<bool> init() async => true;
  @override
  Future<TorrentMetadataResult?> parseMagnet(String url) async => null;
  @override
  Future<MagnetStreamResult?> startStreaming(
          String torrentPathOrUrl, int fileIndex) async =>
      null;
  @override
  Future<MagnetTaskProgress> getTaskInfo(String taskId,
          {int? fileIndex}) async =>
      const MagnetTaskProgress(
          status: 0, downloadSpeed: 0, downloadSize: 0, fileSize: 0);
  @override
  Future<bool> stopTask(String taskId) async => true;
  @override
  Future<void> dispose() async {}
}

class _HealthyFallbackMagnetDriver implements MagnetStreamingEngineDriver {
  String? lastPreparedUrl;
  @override
  String get id => 'http_daemon_mock';
  @override
  String get name => 'Healthy Fallback BT';
  @override
  String get description => 'Healthy fallback driver';
  @override
  bool get isSupported => true;
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<bool> init() async => true;
  @override
  Future<TorrentMetadataResult?> parseMagnet(String url) async {
    lastPreparedUrl = url;
    return const TorrentMetadataResult(
      torrentPath: '08ada5a7a6183aae1e09d831df6748d566095a10',
      multiFile: false,
      fileCount: 1,
      files: [
        TorrentFileItem(
            fileIndex: 0, fileName: 'Demo.mkv', fileSize: 4096, subPath: ''),
      ],
    );
  }

  @override
  Future<MagnetStreamResult?> startStreaming(
          String torrentPathOrUrl, int fileIndex) async =>
      MagnetStreamResult(
        taskId: 'fallback_1',
        streamUrl:
            'http://127.0.0.1:3030/torrents/$torrentPathOrUrl/files/$fileIndex/serve',
        engineId: id,
      );
  @override
  Future<MagnetTaskProgress> getTaskInfo(String taskId,
          {int? fileIndex}) async =>
      const MagnetTaskProgress(
          status: 1, downloadSpeed: 1024, downloadSize: 2048, fileSize: 4096);
  @override
  Future<bool> stopTask(String taskId) async => true;
  @override
  Future<void> dispose() async {}
}

void main() {
  group('RuntimeEnv Uninstaller & Scenario Convergence', () {
    test('hasSandboxArtifact 与 uninstall 精准清理沙箱且不误删系统路径', () async {
      final tmp = await Directory.systemTemp.createTemp('dc_env_uninstall_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final nodeDir = Directory(p.join(tmp.path, 'runtimes', 'node'))
        ..createSync(recursive: true);
      final fakeNode = File(p.join(nodeDir.path, 'node.exe'))
        ..writeAsStringSync('bin');

      expect(
        RuntimeEnvUninstaller.hasSandboxArtifact('node',
            binaryPath: fakeNode.path, sandboxRootOverride: tmp),
        isTrue,
      );
      expect(
        RuntimeEnvUninstaller.hasSandboxArtifact('python',
            binaryPath: r'C:\Python312\python.exe', sandboxRootOverride: tmp),
        isFalse,
      );

      var hostStopped = false;
      var savedCfg = CodeEnvironmentConfig(
          nodePath: fakeNode.path, pythonPath: r'C:\Python312\python.exe');

      final res = await RuntimeEnvUninstaller.uninstall(
        runtimeId: 'node',
        sandboxRootOverride: tmp,
        stopNodeHost: () async => hostStopped = true,
        loadConfig: () async => savedCfg,
        saveConfig: (next) async => savedCfg = next,
        reprobe: (id, cfg) async => RuntimeEnvItem(
          id: id,
          name: 'Node.js',
          category: '外部按需依赖',
          available: false,
          requiredFor: 'CatVod',
          canUninstall: RuntimeEnvUninstaller.hasSandboxArtifact('node',
              sandboxRootOverride: tmp),
        ),
      );

      expect(res['ok'], isTrue);
      expect(hostStopped, isTrue);
      expect(await nodeDir.exists(), isFalse);
      expect(savedCfg.nodePath, isEmpty);
      expect(savedCfg.pythonPath, r'C:\Python312\python.exe');
      expect((res['item'] as Map)['canUninstall'], isFalse);
      expect((res['item'] as Map)['showDownloadControls'], isTrue);
    });

    test('系统或沙箱外自定义运行时不会停止、删除或清空路径', () async {
      final sandbox = await Directory.systemTemp.createTemp('dc_env_sandbox_');
      final external =
          await Directory.systemTemp.createTemp('dc_env_external_');
      addTearDown(() async {
        if (await sandbox.exists()) await sandbox.delete(recursive: true);
        if (await external.exists()) await external.delete(recursive: true);
      });

      for (final id in RuntimeEnvUninstaller.uninstallableIds) {
        final binary = File(p.join(external.path, '$id-runtime.bin'))
          ..writeAsStringSync('external runtime');
        final pathField = '${id}Path';
        var savedConfig =
            CodeEnvironmentConfig.fromJson({pathField: binary.path});
        var saveCalls = 0;
        var stopCalls = 0;
        final result = await RuntimeEnvUninstaller.uninstall(
          runtimeId: id,
          sandboxRootOverride: sandbox,
          stopNodeHost: () async => stopCalls++,
          stopMagnetDaemon: () async => stopCalls++,
          loadConfig: () async => savedConfig,
          saveConfig: (next) async {
            saveCalls++;
            savedConfig = next;
          },
          reprobe: (probeId, cfg) async => RuntimeEnvItem(
            id: probeId,
            name: id,
            category: '外部环境',
            available: true,
            requiredFor: '测试',
            binaryPath: binary.path,
            canUninstall: false,
          ),
        );

        expect(result['removedCount'], 0, reason: id);
        expect(binary.existsSync(), isTrue, reason: id);
        expect(savedConfig.toJson()[pathField], binary.path, reason: id);
        expect(saveCalls, 0, reason: id);
        expect(stopCalls, 0, reason: id);
        expect((result['item'] as Map)['canUninstall'], isFalse, reason: id);
      }
    });

    test('magnet 目录仅有 trackers.txt/settings.json 时不误判为已安装，卸载保留 Tracker',
        () async {
      final sandbox = await Directory.systemTemp.createTemp('dc_mag_meta_');
      addTearDown(() async {
        if (await sandbox.exists()) await sandbox.delete(recursive: true);
      });

      final magDir = Directory(p.join(sandbox.path, 'runtimes', 'magnet'))
        ..createSync(recursive: true);
      final trackers = File(p.join(magDir.path, 'trackers.txt'))
        ..writeAsStringSync('udp://tracker.opentrackr.org:1337/announce\n');
      final settings = File(p.join(magDir.path, 'settings.json'))
        ..writeAsStringSync('{}');

      expect(
        RuntimeEnvUninstaller.hasSandboxArtifact('magnet',
            sandboxRootOverride: sandbox),
        isFalse,
      );
      expect(
        RuntimeEnvUninstaller.hasSandboxArtifact('magnet',
            binaryPath: trackers.path, sandboxRootOverride: sandbox),
        isFalse,
      );

      final fakeBin = File(p.join(magDir.path, 'torrest.exe'))
        ..writeAsStringSync('exe');
      expect(
        RuntimeEnvUninstaller.hasSandboxArtifact('magnet',
            binaryPath: fakeBin.path, sandboxRootOverride: sandbox),
        isTrue,
      );

      var savedCfg = CodeEnvironmentConfig(magnetPath: fakeBin.path);
      final res = await RuntimeEnvUninstaller.uninstall(
        runtimeId: 'magnet',
        sandboxRootOverride: sandbox,
        stopMagnetDaemon: () async {},
        loadConfig: () async => savedCfg,
        saveConfig: (next) async => savedCfg = next,
        reprobe: (id, cfg) async => RuntimeEnvItem(
          id: id,
          name: '磁力解析引擎',
          category: '外部按需依赖',
          available: false,
          requiredFor: 'magnet://',
          canUninstall: RuntimeEnvUninstaller.hasSandboxArtifact('magnet',
              binaryPath: cfg.magnetPath, sandboxRootOverride: sandbox),
        ),
      );

      expect(res['ok'], isTrue);
      expect(res['removedCount'], 1);
      expect(fakeBin.existsSync(), isFalse);
      expect(trackers.existsSync(), isTrue);
      expect(settings.existsSync(), isTrue);
      expect(savedCfg.magnetPath, isEmpty);
      expect((res['item'] as Map)['canUninstall'], isFalse);
      expect((res['item'] as Map)['showDownloadControls'], isTrue);
    });

    test('Android 迅雷内置就绪暴露 thunderBuiltin=true 且隐藏假下载占位 URL', () async {
      final mag = await RuntimeEnvDetectorService.probeMagnet(
        platformOverride: 'android',
        config: const CodeEnvironmentConfig(),
        healthChecker: (_) async => false,
        thunderChecker: () async => true,
      );
      final json = mag.toJson();
      expect(json['isBuiltin'], isTrue);
      expect(json['canUninstall'], isFalse);
      expect(json['thunderBuiltin'], isTrue);
      expect(json['thunderShowDownload'], isFalse);

      final report = RuntimeEnvReport(
        platform: 'android',
        checkedAtMs: 1,
        items: [
          const RuntimeEnvItem(
              id: 'python',
              name: 'Python',
              category: '内置',
              available: true,
              requiredFor: 'py',
              isBuiltin: true),
          const RuntimeEnvItem(
              id: 'node',
              name: 'Node',
              category: '外置',
              available: false,
              requiredFor: 'catvod'),
          const RuntimeEnvItem(
              id: 'java',
              name: 'Java',
              category: '内置',
              available: true,
              requiredFor: 'tvbox',
              isBuiltin: true),
          mag,
        ],
      );
      final reportJson = report.toJson();
      expect(reportJson['tvboxReady'], isTrue);
      expect(reportJson['catvodReady'], isFalse);
      expect(reportJson['magnetReady'], isTrue);

      final envRule = File(p.join('..', 'deepcloud-rules', 'rules', 'tool',
              'toolkit-env-detector', 'rule.json'))
          .readAsStringSync();
      expect(envRule,
          isNot(contains('https://mirror.example/thunder-arm64-v8a.zip')));
      expect(envRule, contains('"删除卸载"'));
      expect(envRule, contains('"已内置就绪"'));
      expect(envRule, contains('"场景一键就绪"'));
    });
  });

  group('Thunder Magnet Unwrap, Tracker Cap & Auto Fallback', () {
    test('prepareForDriver 为 thunder 解包 http/ed2k 并严格限制 tracker 长度', () async {
      final thunderHttp =
          'thunder://${base64Encode(utf8.encode('AAhttps://cdn.example.com/movie.mp4ZZ'))}';
      final unwrapped = await MagnetUriNormalizer.prepareForDriver(thunderHttp,
          driverId: 'thunder', trackersOverride: const []);
      expect(unwrapped, 'https://cdn.example.com/movie.mp4');

      const rawMagnet =
          'magnet:?xt=urn:btih:08ada5a7a6183aae1e09d831df6748d566095a10';
      final manyTrackers =
          List.generate(30, (i) => 'udp://tracker$i.example.org:6969/announce');
      final bounded = await MagnetUriNormalizer.prepareForDriver(
        rawMagnet,
        driverId: 'thunder',
        trackersOverride: manyTrackers,
      );
      final parsed = Uri.parse(bounded);
      expect(
          parsed.queryParametersAll['tr']?.length ?? 0, lessThanOrEqualTo(8));
      expect(bounded.length, lessThanOrEqualTo(1200));
    });

    test('MagnetStreamingManager.parseMagnet 在主引擎失败时自动平滑降级到健康引擎', () async {
      final mgr = MagnetStreamingManager.instance;
      await mgr.disposeAll();
      final failing = _FailingMagnetDriver();
      final fallback = _HealthyFallbackMagnetDriver();
      mgr.registerDriver(failing);
      mgr.registerDriver(fallback);
      await mgr.switchDriver(failing.id);

      final meta = await mgr.parseMagnet(
          'magnet:?xt=urn:btih:08ada5a7a6183aae1e09d831df6748d566095a10');
      expect(meta, isNotNull);
      expect(meta!.files.single.fileName, 'Demo.mkv');
      expect(mgr.activeDriver?.id, fallback.id);

      final stream = await mgr.startStreaming(meta.torrentPath, 0);
      expect(stream?.engineId, fallback.id);
      await mgr.disposeAll();
    });
  });

  group('PlayerRecoveryCoordinator TVBox Proxy Guard', () {
    test('不劫持 127.0.0.1:9978/proxy?do=... 端口，仅改写播放器自用代理并支持 proxy:// 转换',
        () async {
      const tvboxUrl = 'http://127.0.0.1:9978/proxy?do=ali&type=video&id=abc';
      final kept = await PlayerRecoveryCoordinator.prepareMediaTarget(tvboxUrl);
      expect(kept.url, tvboxUrl);
      expect(kept.proxied, isTrue);

      final port = await LocalMediaProxyService.instance.start();
      addTearDown(() => LocalMediaProxyService.instance.stop());

      final tvboxAfterProxyStart =
          await PlayerRecoveryCoordinator.prepareMediaTarget(tvboxUrl);
      expect(tvboxAfterProxyStart.url, tvboxUrl);

      final stalePlayerProxy =
          'http://127.0.0.1:${port + 7}/proxy?url=${Uri.encodeComponent("https://example.com/v.mp4")}';
      final healed =
          await PlayerRecoveryCoordinator.prepareMediaTarget(stalePlayerProxy);
      expect(Uri.parse(healed.url).port, port);

      final rewrittenProxyScheme =
          await PlayerRecoveryCoordinator.prepareMediaTarget(
        'proxy://do=quark&type=m3u8&id=xyz',
        androidTvboxProxyPortOverride: 9978,
      );
      expect(rewrittenProxyScheme.url,
          'http://127.0.0.1:9978/proxy?do=quark&type=m3u8&id=xyz');
      expect(rewrittenProxyScheme.proxied, isTrue);
    });
  });
}
