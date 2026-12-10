import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../engine/catvod/catvod_node_host_client.dart';
import '../engine/python/hiker_python_runner.dart';
import 'dsl_resource_source_store.dart';
import 'netdisk_account_store.dart';
import 'pc_jar_runtime_bridge.dart';

/// 中立沙箱语言运行时原语（nodeWorker / pythonSpider / androidJarBridge）
/// 仅负责按路径加载与透明执行，不硬编码具体商业媒体业务解析。
class NeutralWorkerRuntimeBridge {
  NeutralWorkerRuntimeBridge._();

  static const MethodChannel _jarChannel = MethodChannel('deepcloud/tvbox_jar');

  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> payload)? debugPythonRunnerOverride;

  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> req)? debugNodeRpcOverride;

  static Future<dynamic> executeNodeWorker(
    Map<String, dynamic> step,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    final action = '${step['action'] ?? 'call'}'.trim();
    final sourceId = '${step['sourceId'] ?? ''}'.trim();
    var dirPath = '${step['dirPath'] ?? step['dir'] ?? step['baseUrl'] ?? ''}'.trim();
    if (dirPath.isEmpty && sourceId.isNotEmpty) {
      dirPath = (await DslResourceSourceStore.findById(sourceId))?.baseUrl ?? '';
    }
    final effId = sourceId.isNotEmpty ? sourceId : 'node_worker_${dirPath.hashCode}';

    switch (action) {
      case 'checkSupport':
        return {
          'supported': CatVodNodeHostClient.instance.isSupportedPlatform,
          'platform': kIsWeb ? 'web' : Platform.operatingSystem,
        };
      case 'dispose':
        await CatVodNodeHostClient.instance.dispose();
        return const {'disposed': true};
      case 'load':
        final loaded = await CatVodNodeHostClient.instance.loadSource(effId, dirPath, dio);
        return {'ok': loaded.port != null, 'port': loaded.port, 'error': loaded.error};
      case 'probe':
        if (debugNodeRpcOverride != null) {
          return debugNodeRpcOverride!({'action': 'probe', 'sourceId': effId, 'dirPath': dirPath});
        }
        return CatVodNodeHostClient.instance.probeSource(effId, dirPath, dio);
      case 'rpc':
      case 'call':
      default:
        final path = '${step['path'] ?? '/home'}'.trim();
        final method = '${step['method'] ?? 'POST'}'.trim();
        final body = step['body'] ?? const <String, dynamic>{};
        if (debugNodeRpcOverride != null) {
          return debugNodeRpcOverride!({
            'action': 'rpc',
            'sourceId': effId,
            'dirPath': dirPath,
            'path': path,
            'method': method,
            'body': body,
          });
        }
        return CatVodNodeHostClient.instance.callRpc(
          effId,
          dirPath,
          path: path,
          method: method,
          body: body,
          dio: dio,
          cancelToken: cancelToken,
        );
    }
  }

  static Future<dynamic> executePythonSpider(Map<String, dynamic> step) async {
    final action = '${step['action'] ?? 'invoke'}'.trim();
    final pyPath = '${step['pyPath'] ?? step['path'] ?? ''}'.trim();
    final method = '${step['method'] ?? 'homeContent'}'.trim();
    final args = step['args'] is List ? step['args'] as List : const [];
    final baseExt = '${step['extend'] ?? step['ext'] ?? ''}'.trim();
    final vaultNs = '${step['vaultNamespace'] ?? ''}'.trim();

    final effectiveAction = action == 'probe' ? 'probe' : (action == 'inspect' ? 'inspect' : 'invoke');
    final effectiveExt = effectiveAction == 'invoke'
        ? await NetdiskAccountStore.buildMergedTvboxExtend(
            baseExt,
            namespace: vaultNs,
          )
        : baseExt;

    final payload = <String, dynamic>{
      'action': effectiveAction,
      if (pyPath.isNotEmpty) 'pyPath': pyPath,
      'method': method,
      'args': args,
      'extend': effectiveExt,
    };
    if (debugPythonRunnerOverride != null) {
      return debugPythonRunnerOverride!(payload);
    }
    return HikerPythonRunner.dispatch(payload);
  }

  static Future<dynamic> executeAndroidJarBridge(
    Map<String, dynamic> step, {
    Dio? dio,
  }) async {
    final action = '${step['action'] ?? 'checkSupport'}'.trim();
    final rawCandidates = step['classCandidates'] is List
        ? (step['classCandidates'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList()
        : const <String>[];
    final rawDepJars = step['depJars'] is List
        ? (step['depJars'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList()
        : const <String>[];
    final rawBootstrap = step['bootstrapClasses'] is List
        ? (step['bootstrapClasses'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList()
        : const <String>[];
    final bootstrapMethod = '${step['bootstrapMethod'] ?? ''}'.trim();
    if (!kIsWeb && Platform.isAndroid) {
      try {
        if (action == 'probeDeps') {
          return await _jarChannel.invokeMethod<dynamic>('probeDeps', {
            'depJars': rawDepJars,
            'download': step['download'] == true || '${step['download']}' == 'true',
          });
        }
        if (action == 'invoke') {
          final mergedExt = await NetdiskAccountStore.buildMergedTvboxExtend('${step['ext'] ?? ''}');
          return await _jarChannel.invokeMethod<dynamic>('invoke', {
            'jarPath': '${step['jarPath'] ?? step['path'] ?? ''}',
            'depJars': rawDepJars,
            'className': '${step['className'] ?? ''}',
            'classCandidates': rawCandidates,
            'bootstrapClasses': rawBootstrap,
            if (bootstrapMethod.isNotEmpty) 'bootstrapMethod': bootstrapMethod,
            'method': '${step['method'] ?? ''}',
            'ext': mergedExt,
            'args': step['args'] is List ? step['args'] : const [],
          });
        }
        final res = await _jarChannel.invokeMapMethod<String, dynamic>('checkSupport');
        if (res != null) return res;
      } catch (e) {
        return {'supported': false, 'platform': 'android', 'error': '$e'};
      }
      return const {'supported': true, 'platform': 'android'};
    }
    if (PcJarRuntimeBridge.isDesktopSupported) {
      if (action == 'probeDeps') {
        return PcJarRuntimeBridge.probeDeps(
          dio ?? Dio(),
          depJars: rawDepJars,
          download: step['download'] == true || '${step['download']}' == 'true',
        );
      }
      if (action == 'invoke') {
        final mergedExt = await NetdiskAccountStore.buildMergedTvboxExtend('${step['ext'] ?? ''}');
        return PcJarRuntimeBridge.invoke(
          dio ?? Dio(),
          jarPathOrUrl: '${step['jarPath'] ?? step['path'] ?? ''}',
          depJars: rawDepJars,
          className: '${step['className'] ?? ''}',
          classCandidates: rawCandidates,
          method: '${step['method'] ?? ''}',
          ext: mergedExt,
          args: step['args'] is List ? step['args'] as List : const [],
        );
      }
      return PcJarRuntimeBridge.checkSupport();
    }
    return {
      'supported': false,
      'platform': kIsWeb ? 'web' : Platform.operatingSystem,
      'reason': '当前平台不支持本机运行 .jar，请配置局域网 RemoteSpider 或改用 CMS/JS 源。',
    };
  }
}
