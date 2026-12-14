import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/native_agent_bridge.dart';
import 'package:deepcloud_mobile/core/market/os_file_open_coordinator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('normalizeLaunchArg 支持引号路径、Linux/桌面 file:// URI 与复合扩展名，过滤参数与链接', () {
    expect(
      OsFileOpenCoordinator.normalizeLaunchArg(r'"C:\rules\示例 规则.hkzip"'),
      r'C:\rules\示例 规则.hkzip',
    );
    expect(
      OsFileOpenCoordinator.normalizeLaunchArg('file:///tmp/%E6%B5%8B%E8%AF%95%E5%8C%85.hiker'),
      equals(Uri.parse('file:///tmp/%E6%B5%8B%E8%AF%95%E5%8C%85.hiker').toFilePath()),
    );
    expect(
      OsFileOpenCoordinator.normalizeLaunchArg('/tmp/bundle.hk小程序.zip'),
      '/tmp/bundle.hk小程序.zip',
    );
    expect(OsFileOpenCoordinator.normalizeLaunchArg('--dev'), isNull);
    expect(OsFileOpenCoordinator.normalizeLaunchArg('deepcloud://agent/search'), isNull);
    expect(OsFileOpenCoordinator.normalizeLaunchArg('/tmp/ignore.exe'), isNull);
  });

  test('extractLaunchFilePath 与媒体识别在真实临时文件上正确匹配', () {
    final dir = Directory.systemTemp.createTempSync('dc_file_open_test_');
    try {
      final hkFile = File('${dir.path}${Platform.pathSeparator}demo.hkpkg')..writeAsStringSync('pkg');
      final mp4File = File('${dir.path}${Platform.pathSeparator}clip.mp4')..writeAsStringSync('vid');
      expect(
        OsFileOpenCoordinator.extractLaunchFilePath(['--flag', hkFile.path]),
        hkFile.path,
      );
      expect(OsFileOpenCoordinator.isMediaPath(mp4File.path), isTrue);
      expect(OsFileOpenCoordinator.isMediaPath(hkFile.path), isFalse);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('NativeAgentBridge 接收原生 onOpenFile 回调并返回 OK', () async {
    final bridge = NativeAgentBridge(bus: AppCommandBus.instance);
    final res = await bridge.handleNativeMethodCall(
      const MethodCall('onOpenFile', '/tmp/incoming_test.hkzip'),
    );
    expect(res, {'status': 'OK'});
  });
}
