import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/bridge/native_java_host.dart';
import 'package:deepcloud_mobile/core/engine/python/hiker_python_runner.dart';
import 'package:deepcloud_mobile/core/engine/python/mobile_persistent_python.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NativeJavaHost 超时熔断回归测试', () {
    const channel = NativeJavaHost.channel;

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('invoke 在原生端无响应时按 timeout 熔断返回结构化错误', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        // 模拟原生单线程/Reflector 长期挂起
        await Completer<void>().future;
        return null;
      });

      final res = await NativeJavaHost.invoke(
        {'op': 'capabilities'},
        session: 's1',
        filesDirectory: '/tmp/rules',
        androidForTesting: true,
        timeout: const Duration(milliseconds: 60),
      );

      expect(res['ok'], isFalse);
      expect(res['error'].toString(), contains('timed out'));
    });

    test('close 在原生端无响应时不会永久阻塞', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        await Completer<void>().future;
        return null;
      });

      await NativeJavaHost.close(
        's1',
        androidForTesting: true,
        timeout: const Duration(milliseconds: 40),
      );
    });
  });

  group('HikerPythonRunner 移动端队列防饥饿回归测试', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('hiker_py_queue_test_');
      MobilePersistentPython.resetForTest();
      MobilePersistentPython.debugPlatformOverride = 'android';
      HikerPythonRunner.debugSeriousPythonQueueTimeoutOverride =
          const Duration(milliseconds: 80);
    });

    tearDown(() async {
      HikerPythonRunner.debugSeriousPythonQueueTimeoutOverride = null;
      MobilePersistentPython.resetForTest();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('首个嵌入式 Python 调用挂起超时后，队列释放且后续任务正常完成', () async {
      var callCount = 0;
      MobilePersistentPython.debugRunOverride = ({
        required String workingDir,
        required String bootstrapPy,
      }) async {
        callCount++;
        if (callCount == 1) {
          await Completer<void>().future;
          return 0;
        }
        final match = RegExp(r'sys\.argv\s*=\s*\["[^"]+",\s*"([^"]+)"\]')
            .firstMatch(bootstrapPy);
        final argPath = match!.group(1)!;
        final resFile = File('$argPath.res.json');
        await resFile.writeAsString(jsonEncode({
          'code': '200',
          'data': {'list': [], 'ok': true},
        }));
        return 0;
      };

      final scriptPath = p.join(tempDir.path, 'spider.py');
      await File(scriptPath).writeAsString('# mock');

      final firstFuture = HikerPythonRunner.runViaSeriousPythonForTest(
        scriptPath,
        jsonEncode({'method': 'homeContent'}),
        tempDir.path,
        action: 'invoke',
        method: 'homeContent',
      );
      final secondFuture = HikerPythonRunner.runViaSeriousPythonForTest(
        scriptPath,
        jsonEncode({'method': 'homeContent'}),
        tempDir.path,
        action: 'invoke',
        method: 'homeContent',
      );

      final firstResult = await firstFuture;
      final secondResult = await secondFuture;

      expect(callCount, 2);
      expect(firstResult['__err']?.toString(), contains('队列等待超时'));
      expect(secondResult['ok'], isTrue);
    });
  });
}
