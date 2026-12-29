import 'package:deepcloud_mobile/core/engine/python/python_executable_resolver.dart';
import 'package:deepcloud_mobile/core/market/os_file_open_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PythonExecutableResolver.applySystemProxyToEnv', () {
    test('无显式代理环境变量时自动注入系统代理并保留回环直连', () {
      final env = <String, String>{};
      PythonExecutableResolver.applySystemProxyToEnv(
        env,
        proxyDirective: 'PROXY 127.0.0.1:7897',
      );
      expect(env['HTTP_PROXY'], 'http://127.0.0.1:7897');
      expect(env['HTTPS_PROXY'], 'http://127.0.0.1:7897');
      expect(env['http_proxy'], 'http://127.0.0.1:7897');
      expect(env['https_proxy'], 'http://127.0.0.1:7897');
      expect(env['NO_PROXY'], 'localhost,127.0.0.1,::1');
      expect(env['no_proxy'], 'localhost,127.0.0.1,::1');
    });

    test('已有显式代理环境变量时绝不覆盖', () {
      final env = <String, String>{'HTTPS_PROXY': 'http://10.0.0.2:8888'};
      PythonExecutableResolver.applySystemProxyToEnv(
        env,
        proxyDirective: 'PROXY 127.0.0.1:7897',
      );
      expect(env['HTTPS_PROXY'], 'http://10.0.0.2:8888');
      expect(env.containsKey('HTTP_PROXY'), isFalse);
    });

    test('DIRECT 或空指令时不注入代理变量', () {
      final env = <String, String>{};
      PythonExecutableResolver.applySystemProxyToEnv(env, proxyDirective: 'DIRECT');
      PythonExecutableResolver.applySystemProxyToEnv(env, proxyDirective: null);
      expect(env, isEmpty);
    });

    test('已有 NO_PROXY 时保持原样', () {
      final env = <String, String>{'NO_PROXY': '127.0.0.1,*.local'};
      PythonExecutableResolver.applySystemProxyToEnv(
        env,
        proxyDirective: 'http://127.0.0.1:7897',
      );
      expect(env['HTTP_PROXY'], 'http://127.0.0.1:7897');
      expect(env['NO_PROXY'], '127.0.0.1,*.local');
    });
  });

  group('OsFileOpenCoordinator.normalizeLaunchArg', () {
    test('完整保留含中文方括号路径的独立 Python 文件', () {
      const sample = r'D:\adobeTemp\[综合]YouTube.py';
      expect(OsFileOpenCoordinator.normalizeLaunchArg(sample), sample);
      expect(OsFileOpenCoordinator.normalizeLaunchArg('"$sample"'), sample);
    });
  });
}
