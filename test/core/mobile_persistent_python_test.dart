import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:deepcloud_mobile/core/engine/python/hiker_python_runner.dart';
import 'package:deepcloud_mobile/core/engine/python/mobile_persistent_python.dart';
import 'package:deepcloud_mobile/core/engine/python/pyspider_embedded_script.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_detector_service.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dc_mobile_py_test_');
    MobilePersistentPython.resetForTest();
  });

  tearDown(() {
    MobilePersistentPython.resetForTest();
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('MobilePersistentPython 跨端路径与环境配置', () {
    test('buildPythonPathEntries 保序去重并置顶工作目录', () {
      final iosPaths = MobilePersistentPython.buildPythonPathEntries(
        '/var/mobile/work',
        extraPaths: [
          '/App/python.bundle/site-packages',
          '/App/python.bundle/stdlib',
          '/App/python.bundle/stdlib/lib-dynload',
          '/var/mobile/work',
          '',
        ],
      );
      expect(iosPaths, [
        '/var/mobile/work',
        '/App/python.bundle/site-packages',
        '/App/python.bundle/stdlib',
        '/App/python.bundle/stdlib/lib-dynload',
      ]);
    });

    test('RuntimeEnvDetectorService 识别 Android 与 iOS 内置持久化 Python 且不暴露内部实现词', () async {
      final ios = await RuntimeEnvDetectorService.probePython(platformOverride: 'ios');
      expect(ios.available, isTrue);
      expect(ios.binaryPath, isEmpty);
      expect(ios.version, contains('内置'));
      expect(ios.note, isNot(contains('CPython')));

      final android = await RuntimeEnvDetectorService.probePython(platformOverride: 'android');
      expect(android.available, isTrue);
      expect(android.binaryPath, isEmpty);

      final web = await RuntimeEnvDetectorService.probePython(platformOverride: 'web');
      expect(web.available, isFalse);
    });
  });

  group('嵌入式脚手架隔离与 stdout 恢复契约', () {
    test('buildBootstrapPy 使用独立 _ns 命名空间且关闭源码文件句柄', () {
      final py = MobilePersistentPython.buildBootstrapPy(
        r'C:\app\pyspider_entry.py',
        r'C:\app\tmp_sp_1.json',
        r'C:\app\work',
      );
      expect(py, contains('_ns = {"__name__": "__main__", "__file__": "C:/app/pyspider_entry.py"}'));
      expect(py, contains('_f.close()'));
      expect(py, contains('exec(compile(_src, "C:/app/pyspider_entry.py", "exec"), _ns)'));
    });

    test('pyspider_entry.py 捕获 BaseException、注入 certifi 证书且在 finally 恢复 sys.stdout', () {
      expect(PySpiderEmbeddedScript.entrySource, contains('except BaseException as e:'));
      expect(PySpiderEmbeddedScript.entrySource, contains('finally:\n        sys.stdout = _proto_stdout'));
      expect(PySpiderEmbeddedScript.entrySource, contains('os.environ["SSL_CERT_FILE"] = _ca'));
      expect(PySpiderEmbeddedScript.entrySource, contains('"inst": [k for k, ok in mods.items() if ok]'));
    });

    test('requirements-mobile.txt 覆盖移动端爬虫与诊断所需全部基础模块', () {
      final reqFile = File('requirements-mobile.txt');
      expect(reqFile.existsSync(), isTrue);
      final reqs = reqFile
          .readAsLinesSync()
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty && !l.startsWith('#'))
          .toSet();
      expect(
        reqs,
        containsAll(<String>[
          'requests',
          'urllib3',
          'certifi',
          'idna',
          'charset-normalizer',
          'beautifulsoup4',
          'soupsieve',
          'pyquery',
          'cssselect',
          'lxml',
          'pycryptodome',
          'pycryptodomex',
        ]),
      );
    });
  });

  group('HikerPythonRunner 移动端持久化路由、串行队列与 iOS 安全回落', () {
    String extractArgPath(String bootstrapPy) {
      final m = RegExp(r'sys\.argv = \["[^"]+", "([^"]+)"\]').firstMatch(bootstrapPy);
      expect(m, isNotNull);
      return m!.group(1)!;
    }

    test('Android 与 iOS 均优先走 MobilePersistentPython 且成功解包结果', () async {
      for (final plat in ['android', 'ios']) {
        MobilePersistentPython.resetForTest();
        MobilePersistentPython.debugPlatformOverride = plat;
        var persistentCalls = 0;
        var fallbackCalls = 0;

        MobilePersistentPython.debugRunOverride = ({
          required String workingDir,
          required String bootstrapPy,
        }) async {
          persistentCalls++;
          final argPath = extractArgPath(bootstrapPy);
          await File('$argPath.res.json').writeAsString(
            jsonEncode({'code': '200', 'data': {'list': [{'vod_id': '1', 'vod_name': plat}]}}),
          );
          return 0;
        };
        MobilePersistentPython.debugFallbackOverride = (_, __) async {
          fallbackCalls++;
        };

        final result = await HikerPythonRunner.runViaSeriousPythonForTest(
          p.join(tempDir.path, 'pyspider_entry.py'),
          jsonEncode({'action': 'invoke', 'method': 'homeContent'}),
          tempDir.path,
          method: 'homeContent',
        );

        expect(persistentCalls, equals(1));
        expect(fallbackCalls, equals(0));
        expect(result['list'][0]['vod_name'], equals(plat));
      }
    });

    test('iOS 当持久化 CPython 符号缺失时安全回落至 SeriousPython', () async {
      MobilePersistentPython.debugPlatformOverride = 'ios';
      var fallbackCalls = 0;

      MobilePersistentPython.debugRunOverride = ({
        required String workingDir,
        required String bootstrapPy,
      }) async {
        throw const MobilePythonSymbolsUnavailableException('symbols stripped');
      };
      MobilePersistentPython.debugFallbackOverride = (scriptPath, bootstrapPy) async {
        fallbackCalls++;
        final argPath = extractArgPath(bootstrapPy);
        await File('$argPath.res.json').writeAsString(
          jsonEncode({'code': '200', 'data': {'list': [{'vod_id': 'ios_fb', 'vod_name': '回落成功'}]}}),
        );
      };

      final result = await HikerPythonRunner.runViaSeriousPythonForTest(
        p.join(tempDir.path, 'pyspider_entry.py'),
        jsonEncode({'action': 'invoke', 'method': 'homeContent'}),
        tempDir.path,
        method: 'homeContent',
      );

      expect(fallbackCalls, equals(1));
      expect(result['list'][0]['vod_id'], equals('ios_fb'));
    });

    test('Android 不回落至不安全重启并透传非零退出码或异常信息', () async {
      MobilePersistentPython.debugPlatformOverride = 'android';
      var fallbackCalls = 0;

      MobilePersistentPython.debugRunOverride = ({
        required String workingDir,
        required String bootstrapPy,
      }) async => 2;
      MobilePersistentPython.debugFallbackOverride = (_, __) async {
        fallbackCalls++;
      };

      final nonZeroRes = await HikerPythonRunner.runViaSeriousPythonForTest(
        p.join(tempDir.path, 'pyspider_entry.py'),
        jsonEncode({'action': 'invoke', 'method': 'homeContent'}),
        tempDir.path,
        method: 'homeContent',
      );
      expect(fallbackCalls, equals(0));
      expect(nonZeroRes['list'][0]['vod_remarks'], contains('非零退出码 (2)'));

      MobilePersistentPython.debugRunOverride = ({
        required String workingDir,
        required String bootstrapPy,
      }) async {
        throw const MobilePythonSymbolsUnavailableException('android lib missing');
      };
      final errRes = await HikerPythonRunner.runViaSeriousPythonForTest(
        p.join(tempDir.path, 'pyspider_entry.py'),
        jsonEncode({'action': 'invoke', 'method': 'homeContent'}),
        tempDir.path,
        method: 'homeContent',
      );
      expect(fallbackCalls, equals(0));
      expect(errRes['list'][0]['vod_remarks'], contains('android lib missing'));
    });

    test('并发调用通过串行队列严格顺序执行不重入', () async {
      MobilePersistentPython.debugPlatformOverride = 'ios';
      final events = <String>[];
      final firstGate = Completer<void>();

      var seq = 0;
      MobilePersistentPython.debugRunOverride = ({
        required String workingDir,
        required String bootstrapPy,
      }) async {
        final id = ++seq;
        events.add('start_$id');
        if (id == 1) {
          await firstGate.future;
        }
        final argPath = extractArgPath(bootstrapPy);
        await File('$argPath.res.json').writeAsString(
          jsonEncode({'code': '200', 'data': {'list': [{'vod_id': '$id', 'vod_name': 'item_$id'}]}}),
        );
        events.add('end_$id');
        return 0;
      };

      final f1 = HikerPythonRunner.runViaSeriousPythonForTest(
        p.join(tempDir.path, 'pyspider_entry.py'),
        jsonEncode({'action': 'invoke', 'method': 'homeContent'}),
        tempDir.path,
        method: 'homeContent',
      );
      final f2 = HikerPythonRunner.runViaSeriousPythonForTest(
        p.join(tempDir.path, 'pyspider_entry.py'),
        jsonEncode({'action': 'invoke', 'method': 'homeContent'}),
        tempDir.path,
        method: 'homeContent',
      );

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(events, ['start_1']);
      firstGate.complete();

      final results = await Future.wait([f1, f2]);
      expect(events, ['start_1', 'end_1', 'start_2', 'end_2']);
      expect(results[0]['list'][0]['vod_id'], equals('1'));
      expect(results[1]['list'][0]['vod_id'], equals('2'));
    });
  });
}
