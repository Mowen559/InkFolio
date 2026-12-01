import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/python/python_executable_resolver.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_toolkit_catalog_router.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_detector_service.dart';
import 'package:deepcloud_mobile/core/workbench/code_environment_config.dart';
import 'package:deepcloud_mobile/presentation/toolkits/env_detector_sheet.dart';

void main() {
  group('RuntimeEnvDetectorService 轻量化多环境探测测试', () {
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
      );

      expect(report.byId('node')?.available, isFalse);
      expect(report.byId('java')?.available, isTrue);
      expect(report.byId('java')?.version, 'SDK 34');
      expect(report.byId('java')?.binaryPath, isNot(contains('Dalvik')));
      expect(report.byId('python')?.available, isTrue);
      expect(report.byId('python')?.binaryPath, isEmpty);
      expect(report.byId('python')?.note, isNot(contains('CPython')));
    });

    test('PythonExecutableResolver 优先置顶自定义路径 & DslToolkitCatalogRouter 支持 envDetector', () async {
      PythonExecutableResolver.resetCacheForTest();
      PythonExecutableResolver.setCustomPythonPath(r'D:\MyCustomPy\python.exe');
      final candidates = PythonExecutableResolver.resolveOrderedCandidatesSync();
      expect(candidates.first, r'D:\MyCustomPy\python.exe');
      PythonExecutableResolver.resetCacheForTest();

      final routed = await DslToolkitCatalogRouter.queryToolkit(
        {'toolkit': 'envDetector', 'action': 'probeJava'},
        Dio(),
      );
      expect(routed, isA<Map<String, dynamic>>());
      expect((routed as Map)['id'], 'java');
    });

    testWidgets('EnvDetectorSheet 渲染探测卡片并支持点击重新检测', (tester) async {
      var probeCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EnvDetectorSheet(
              probeOverride: () async {
                probeCount++;
                return const RuntimeEnvReport(
                  platform: 'windows',
                  checkedAtMs: 1,
                  items: [
                    RuntimeEnvItem(
                      id: 'quickjs',
                      name: '内置脚本与网页引擎',
                      category: '内置核心',
                      available: true,
                      requiredFor: '常规规则脚本与组件',
                      version: '已内置',
                    ),
                    RuntimeEnvItem(
                      id: 'java',
                      name: 'Java / Jar 运行时',
                      category: '外部按需依赖',
                      available: false,
                      requiredFor: '桌面 Java 工具 & Android .jar',
                      note: '未检测到 JDK',
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('运行环境检测'), findsOneWidget);
      expect(find.text('内置脚本与网页引擎'), findsOneWidget);
      expect(find.text('Java / Jar 运行时'), findsOneWidget);
      expect(find.textContaining('QuickJS'), findsNothing);
      expect(find.textContaining('轻量化宿主'), findsNothing);
      expect(probeCount, 1);

      await tester.tap(find.byTooltip('重新检测'));
      await tester.pumpAndSettle();
      expect(probeCount, 2);
    });
  });
}
