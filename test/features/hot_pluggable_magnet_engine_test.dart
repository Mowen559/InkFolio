import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/magnet/magnet_driver.dart';
import 'package:deepcloud_mobile/core/player/magnet/magnet_models.dart';
import 'package:deepcloud_mobile/core/player/magnet/magnet_manager.dart';
import 'package:deepcloud_mobile/core/player/thunder_service.dart';

/// 模拟第三方开源驱动实现 (例如基于 librqbit 的 Rust FFI 或外部 Daemon)
class MockLibrqbitDriver implements MagnetStreamingEngineDriver {
  bool initialized = false;
  bool isStopped = false;

  @override
  String get id => 'librqbit_mock';

  @override
  String get name => 'librqbit 模拟驱动 (Rust)';

  @override
  String get description => '用于验证运行时动态热插拔的测试驱动';

  @override
  bool get isSupported => true;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<bool> init() async {
    initialized = true;
    return true;
  }

  @override
  Future<TorrentMetadataResult?> parseMagnet(String url) async {
    return TorrentMetadataResult(
      torrentPath: '/mock/librqbit.torrent',
      multiFile: true,
      fileCount: 2,
      files: const [
        TorrentFileItem(fileIndex: 0, fileName: 'Movie.mp4', fileSize: 1048576000, subPath: ''),
        TorrentFileItem(fileIndex: 1, fileName: 'info.nfo', fileSize: 1024, subPath: ''),
      ],
    );
  }

  @override
  Future<MagnetStreamResult?> startStreaming(String torrentPathOrUrl, int fileIndex) async {
    return MagnetStreamResult(
      taskId: 'mock_task_99',
      streamUrl: 'http://127.0.0.1:3030/torrents/0/stream',
      engineId: id,
    );
  }

  @override
  Future<MagnetTaskProgress> getTaskInfo(String taskId, {int? fileIndex}) async {
    return const MagnetTaskProgress(
      status: 1,
      downloadSpeed: 10485760, // 10 MB/s
      downloadSize: 200000000,
      fileSize: 1048576000,
    );
  }

  @override
  Future<bool> stopTask(String taskId) async {
    isStopped = true;
    return true;
  }

  @override
  Future<void> dispose() async {
    initialized = false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('磁力流媒体解析引擎统一抽象与热插拔驱动架构测试', () {
    setUp(() async {
      // 重置为干净状态
      await MagnetStreamingManager.instance.disposeAll();
    });

    test('1. 验证内置驱动注册与初始平台探针', () {
      final manager = MagnetStreamingManager.instance;
      final drivers = manager.registeredDrivers;

      // 默认内置 ThunderEngineDriver 与 HttpDaemonEngineDriver
      expect(drivers.length, greaterThanOrEqualTo(2));
      final ids = drivers.map((d) => d.id).toList();
      expect(ids.contains('thunder'), isTrue);
      expect(ids.contains('http_daemon'), isTrue);

      final supported = manager.getSupportedDrivers();
      expect(supported.isNotEmpty, isTrue);
    });

    test('2. 验证第三方驱动动态热插拔注册 (registerDriver) 与注销 (unregisterDriver)', () {
      final manager = MagnetStreamingManager.instance;
      final mockDriver = MockLibrqbitDriver();

      // 注册新驱动
      manager.registerDriver(mockDriver);
      expect(manager.registeredDrivers.any((d) => d.id == 'librqbit_mock'), isTrue);

      // 注销驱动
      manager.unregisterDriver('librqbit_mock');
      expect(manager.registeredDrivers.any((d) => d.id == 'librqbit_mock'), isFalse);
    });

    test('3. 验证运行时动态热切换引擎 (switchDriver) 与面向契约解析', () async {
      final manager = MagnetStreamingManager.instance;
      final mockDriver = MockLibrqbitDriver();
      manager.registerDriver(mockDriver);

      // 热切换至 mock 驱动
      final switched = await manager.switchDriver('librqbit_mock');
      expect(switched, isTrue);
      expect(manager.activeDriverId, 'librqbit_mock');
      expect(manager.activeDriver?.name, 'librqbit 模拟驱动 (Rust)');

      // 面向抽象层调用 parseMagnet
      final metadata = await manager.parseMagnet('magnet:?xt=urn:btih:mockhash123');
      expect(metadata, isNotNull);
      expect(metadata!.files.length, 2);
      expect(metadata.videoFiles.length, 1);
      expect(metadata.videoFiles.first.fileName, 'Movie.mp4');

      // 启动边下边播
      final streamRes = await manager.startStreaming(metadata.torrentPath, 0);
      expect(streamRes, isNotNull);
      expect(streamRes!.streamUrl, 'http://127.0.0.1:3030/torrents/0/stream');
      expect(streamRes.engineId, 'librqbit_mock');
      expect(manager.currentTaskId, 'mock_task_99');

      // 进度与速率
      final progress = await manager.getTaskInfo();
      expect(progress.downloadSpeed, 10485760);
      expect(progress.formattedSpeed, '10.0 MB/s');

      // 停止任务并释放
      final stopped = await manager.stopTask();
      expect(stopped, isTrue);
      expect(mockDriver.isStopped, isTrue);
      expect(manager.currentTaskId, isNull);
    });

    test('4. 验证 ThunderService 兼容层门面委托契约一致性', () async {
      // 验证静态工具方法一致
      expect(ThunderService.isMagnetOrThunder('magnet:?xt=urn:btih:abc'), isTrue);
      expect(ThunderService.isMagnetOrThunder('https://test.com/1.m3u8'), isFalse);

      // 验证空任务停止幂等性
      final stopped = await ThunderService.instance.stopTask(-1);
      expect(stopped, isTrue);
    });
  });
}
