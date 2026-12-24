import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../engine/catvod/catvod_node_host_client.dart';
import '../engine/catvod/catvod_restricted_fallback_helper.dart';
import '../engine/python/hiker_python_runner.dart';
import 'dsl_resource_source_store.dart';
import 'ios_jar_runtime_bridge.dart';
import 'netdisk_account_store.dart';
import 'netdisk_share_resolver.dart';
import 'neutral_drpy_local_helper.dart';
import 'pc_jar_runtime_bridge.dart';
import 'toolkit_models.dart';

/// 中立沙箱语言运行时原语（nodeWorker / pythonSpider / androidJarBridge）
/// 仅负责按路径加载与透明执行，不硬编码具体商业媒体业务解析。
class NeutralWorkerRuntimeBridge {
  NeutralWorkerRuntimeBridge._();

  static const MethodChannel _jarChannel = MethodChannel('deepcloud/tvbox_jar');

  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> payload)?
      debugPythonRunnerOverride;

  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> req)?
      debugNodeRpcOverride;

  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> req)?
      debugAndroidJarInvokeOverride;

  static Future<dynamic> executeNodeWorker(
    Map<String, dynamic> step,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    final action = '${step['action'] ?? 'call'}'.trim();
    final sourceId = '${step['sourceId'] ?? ''}'.trim();
    var dirPath =
        '${step['dirPath'] ?? step['dir'] ?? step['baseUrl'] ?? ''}'.trim();
    if (dirPath.isEmpty && sourceId.isNotEmpty) {
      dirPath =
          (await DslResourceSourceStore.findById(sourceId))?.baseUrl ?? '';
    }
    final effId =
        sourceId.isNotEmpty ? sourceId : 'node_worker_${dirPath.hashCode}';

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
        final loaded =
            await CatVodNodeHostClient.instance.loadSource(effId, dirPath, dio);
        return {
          'ok': loaded.port != null,
          'port': loaded.port,
          'error': loaded.error
        };
      case 'probe':
        if (debugNodeRpcOverride != null) {
          return debugNodeRpcOverride!(
              {'action': 'probe', 'sourceId': effId, 'dirPath': dirPath});
        }
        return CatVodRestrictedFallbackHelper.probeWithRelay(effId, dirPath, dio);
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

    final effectiveAction = action == 'probe'
        ? 'probe'
        : (action == 'inspect' ? 'inspect' : 'invoke');
    final hint = effectiveAction == 'invoke' ? _providerHintForStep(step) : '';
    final effectiveExt = effectiveAction == 'invoke'
        ? await NetdiskAccountStore.buildMergedTvboxExtend(
            baseExt,
            namespace: vaultNs,
            providerHint: hint,
          )
        : baseExt;

    Map<String, dynamic> buildPayload(String ext) => <String, dynamic>{
          'action': effectiveAction,
          if (pyPath.isNotEmpty) 'pyPath': pyPath,
          'method': method,
          'args': args,
          'extend': ext,
        };

    final payload = buildPayload(effectiveExt);
    if (debugPythonRunnerOverride != null) {
      final first = await debugPythonRunnerOverride!(payload);
      if (effectiveAction != 'invoke') return first;
      final provider =
          NetdiskAccountStore.providerFromAuthDiagnostic(_jarDiagnosticText(first));
      if (provider == null) return first;
      final retryExt = await NetdiskAccountStore.buildMergedTvboxExtend(
        baseExt,
        namespace: vaultNs,
        providerHint: _providerHintForStep(step, providerOverride: provider),
      );
      if (retryExt == effectiveExt) return first;
      return debugPythonRunnerOverride!(buildPayload(retryExt));
    }
    final first = await HikerPythonRunner.dispatch(payload);
    if (effectiveAction != 'invoke') return first;
    final provider =
        NetdiskAccountStore.providerFromAuthDiagnostic(_jarDiagnosticText(first));
    if (provider == null) return first;
    final retryExt = await NetdiskAccountStore.buildMergedTvboxExtend(
      baseExt,
      namespace: vaultNs,
      providerHint: _providerHintForStep(step, providerOverride: provider),
    );
    if (retryExt == effectiveExt) return first;
    return HikerPythonRunner.dispatch(buildPayload(retryExt));
  }

  static final Set<String> _warmedJarKeys = {};
  static bool _jarWarmupRunning = false;

  /// 有界后台静默预热：仅预热首个未预热的 `tvbox_jar` 站点，并发上限 = 1。
  static Future<void> warmupTvboxJarSources(Iterable<ToolkitResourceEntry> entries, {Dio? dio}) async {
    if (_jarWarmupRunning) return;
    final target = entries.cast<ToolkitResourceEntry?>().firstWhere(
          (e) => e != null && e.kind == 'tvbox_jar' && e.spiderUrl.trim().isNotEmpty && !_warmedJarKeys.contains('${e.spiderUrl.trim()}|${e.baseUrl.trim()}'),
          orElse: () => null,
        );
    if (target == null) return;
    final key = '${target.spiderUrl.trim()}|${target.baseUrl.trim()}';
    _jarWarmupRunning = true;
    try {
      final api = target.baseUrl.trim();
      final clean = api.startsWith('csp_') ? api.substring(4) : api;
      final cands = ['com.github.catvod.spider.$clean', 'com.github.catvod.spider.$api', api];
      if (!kIsWeb && Platform.isAndroid) {
        await _jarChannel.invokeMethod<dynamic>('warmup', {'jarPath': target.spiderUrl.trim(), 'depJars': const <String>[], 'classCandidates': cands});
      } else if (PcJarRuntimeBridge.isDesktopSupported) {
        await PcJarRuntimeBridge.warmup(dio ?? Dio(), jarPathOrUrl: target.spiderUrl.trim(), className: api, classCandidates: cands, ext: target.ext);
      }
      _warmedJarKeys.add(key);
    } catch (_) {} finally {
      _jarWarmupRunning = false;
    }
  }

  static Future<dynamic> executeAndroidJarBridge(
    Map<String, dynamic> step, {
    Dio? dio,
    CancelToken? cancelToken,
  }) async {
    final action = '${step['action'] ?? 'checkSupport'}'.trim();
    if (cancelToken?.isCancelled == true) {
      return const {'ok': false, 'cancelled': true, 'error': '请求已取消'};
    }
    final rawCandidates = step['classCandidates'] is List ? (step['classCandidates'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList() : const <String>[];
    final rawDepJars = step['depJars'] is List ? (step['depJars'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList() : const <String>[];
    final rawBootstrap = step['bootstrapClasses'] is List ? (step['bootstrapClasses'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList() : const <String>[];
    final bootstrapMethod = '${step['bootstrapMethod'] ?? ''}'.trim();
    if (!kIsWeb && (Platform.isAndroid || debugAndroidJarInvokeOverride != null)) {
      try {
        if (action == 'probeDeps') {
          return await _jarChannel.invokeMethod<dynamic>('probeDeps', {
            'depJars': rawDepJars,
            'download':
                step['download'] == true || '${step['download']}' == 'true',
          });
        }
        if (action == 'invoke') {
          return _invokeJarWithCredentialFallback(
              step,
              (mergedExt, driveCredentials, resetInstance) async {
                if (cancelToken?.isCancelled == true) {
                  return const {'ok': false, 'cancelled': true, 'error': '请求已取消'};
                }
                final channelArgs = <String, dynamic>{
                  'jarPath': '${step['jarPath'] ?? step['path'] ?? ''}',
                  'depJars': rawDepJars,
                  'className': '${step['className'] ?? ''}',
                  'classCandidates': rawCandidates,
                  'bootstrapClasses': rawBootstrap,
                  if (bootstrapMethod.isNotEmpty)
                    'bootstrapMethod': bootstrapMethod,
                  'method': '${step['method'] ?? ''}',
                  'ext': mergedExt,
                  'args': step['args'] is List ? step['args'] : const [],
                  'driveCredentials': driveCredentials,
                  'resetInstance': resetInstance,
                  if (step['forceRetry'] == true) 'forceRetry': true,
                };
                final override = debugAndroidJarInvokeOverride;
                final out = override != null
                    ? await override(channelArgs)
                    : await _jarChannel.invokeMethod<dynamic>('invoke', channelArgs);
                if (cancelToken?.isCancelled == true) {
                  return const {'ok': false, 'cancelled': true, 'error': '请求已取消'};
                }
                return out;
              });
        }
        final res =
            await _jarChannel.invokeMapMethod<String, dynamic>('checkSupport');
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
        return _invokeJarWithCredentialFallback(
            step,
            (mergedExt, driveCredentials, resetInstance) => PcJarRuntimeBridge.invoke(
                  dio ?? Dio(),
                  jarPathOrUrl: '${step['jarPath'] ?? step['path'] ?? ''}',
                  depJars: rawDepJars,
                  className: '${step['className'] ?? ''}',
                  classCandidates: rawCandidates,
                  method: '${step['method'] ?? ''}',
                  ext: mergedExt,
                  args: step['args'] is List ? step['args'] as List : const [],
                  driveCredentials: driveCredentials,
                  resetInstance: resetInstance,
                  forceRetry: step['forceRetry'] == true,
                  cancelToken: cancelToken,
                ));
      }
      return PcJarRuntimeBridge.checkSupport();
    }
    if (IosJarRuntimeBridge.isSupported) {
      if (action == 'invoke') {
        return _invokeJarWithCredentialFallback(
            step,
            (ext, creds, reset) => IosJarRuntimeBridge.invoke(
                  dio ?? Dio(), jarPathOrUrl: '${step['jarPath'] ?? step['path'] ?? ''}',
                  depJars: rawDepJars, className: '${step['className'] ?? ''}', classCandidates: rawCandidates,
                  method: '${step['method'] ?? ''}', ext: ext, args: step['args'] is List ? step['args'] as List : const [],
                  driveCredentials: creds, resetInstance: reset, forceRetry: step['forceRetry'] == true, cancelToken: cancelToken,
                ));
      }
      return IosJarRuntimeBridge.checkSupport();
    }
    return {
      'supported': false,
      'platform': kIsWeb ? 'web' : Platform.operatingSystem,
      'reason': '当前平台不支持本机运行 .jar，请配置局域网 RemoteSpider 或改用 CMS/JS 源。',
    };
  }

  static String _providerHintForStep(
    Map<String, dynamic> step, {
    String providerOverride = '',
  }) {
    final args = step['args'] is List ? step['args'] as List : const [];
    final playTarget =
        '${step['url'] ?? (args.length > 1 ? args[1] : '')}'.trim();
    final provider = providerOverride.trim().isNotEmpty
        ? providerOverride.trim()
        : (playTarget.isEmpty
            ? null
            : NetdiskShareResolver.detectProvider(playTarget));
    return [
      step['sourceTitle'],
      step['title'],
      step['flag'],
      step['className'],
      step['sourceId'],
      step['pyPath'],
      step['path'],
      step['url'],
      playTarget,
      provider,
    ].where((value) => value != null && '$value'.trim().isNotEmpty).join(' ');
  }

  @visibleForTesting
  static Future<String> buildTvboxJarExtend(Map<String, dynamic> step,
      {String providerOverride = ''}) {
    final rawExt = '${step['ext'] ?? step['extend'] ?? ''}'.trim();
    return NetdiskAccountStore.buildMergedTvboxExtend(
      rawExt,
      providerHint: _providerHintForStep(step, providerOverride: providerOverride),
    );
  }

  @visibleForTesting
  static Future<Map<String, String>> collectTvboxJarCredentials(
    Map<String, dynamic> step, {
    String providerOverride = '',
  }) {
    final rawExt = '${step['ext'] ?? step['extend'] ?? ''}'.trim();
    return NetdiskAccountStore.collectScopedTvboxCredentials(
      rawExt,
      providerHint: _providerHintForStep(step, providerOverride: providerOverride),
    );
  }

  static bool _shouldInjectDriveCredentials(Map<String, dynamic> step) {
    final method = '${step['method'] ?? ''}'.trim().toLowerCase();
    if (method == 'playercontent' || method == 'play' || method == 'detailcontent') return true;
    final hint = _providerHintForStep(step).toLowerCase();
    if (hint.isEmpty) return false;
    return RegExp(r'quark|夸克|uc|baidu|百度|ali|阿里|115|thunder|xunlei|迅雷|189|tianyi|天翼|123pan|pan123|guangya|光鸭|bili|网盘|pan').hasMatch(hint);
  }

  static Future<dynamic> _invokeJarWithCredentialFallback(
    Map<String, dynamic> step,
    Future<dynamic> Function(
      String ext,
      Map<String, String> driveCredentials,
      bool resetInstance,
    ) invoke,
  ) async {
    final rawExt = '${step['ext'] ?? step['extend'] ?? ''}'.trim();
    final injectCreds = _shouldInjectDriveCredentials(step);
    final firstExt = injectCreds ? await buildTvboxJarExtend(step) : rawExt;
    final firstCredentials = injectCreds ? await collectTvboxJarCredentials(step) : const <String, String>{};
    final args = step['args'] is List ? step['args'] as List : const [];
    final target = '${step['url'] ?? (args.length > 1 ? args[1] : '')}'.trim();
    final targetProvider =
        target.isEmpty ? null : NetdiskShareResolver.detectProvider(target);
    debugPrint(
        '[TVBoxAuthBridge] method=${step['method'] ?? ''} targetProvider=${targetProvider ?? 'unknown'} quarkCredentialPresent=${_hasProviderCredential(firstExt, 'quark') || firstCredentials.containsKey('quark')}');
    dynamic firstResult;
    try {
      firstResult = await invoke(firstExt, firstCredentials, false);
    } catch (error) {
      debugPrint('[TVBoxAuthBridge] invokeFailed type=${error.runtimeType}');
      rethrow;
    }
    final provider = NetdiskAccountStore.providerFromAuthDiagnostic(
        _jarDiagnosticText(firstResult));
    if (provider == null) {
      debugPrint(
          '[TVBoxAuthBridge] result=${firstResult.runtimeType} authProvider=none retry=false shape=${_safeResultShape(firstResult)}');
      return firstResult;
    }
    final retryExt =
        await buildTvboxJarExtend(step, providerOverride: provider);
    final retryCredentials =
        await collectTvboxJarCredentials(step, providerOverride: provider);
    final willRetry = retryExt != firstExt ||
        !mapEquals(retryCredentials, firstCredentials);
    debugPrint(
        '[TVBoxAuthBridge] authProvider=$provider retry=$willRetry ${provider}CredentialPresent=${_hasProviderCredential(retryExt, provider) || retryCredentials.containsKey(provider)}');
    if (!willRetry) return firstResult;
    return invoke(retryExt, retryCredentials, true);
  }

  static bool _hasProviderCredential(String ext, String provider) {
    try {
      final decoded = jsonDecode(ext);
      if (decoded is! Map) return false;
      return NetdiskAccountStore.metaOf(provider).tvboxExtendKeys.any(
            (key) => '${decoded[key] ?? ''}'.trim().isNotEmpty,
          );
    } catch (_) {
      return false;
    }
  }

  static String _jarDiagnosticText(dynamic value) {
    if (value is String) {
      final text = value.trim();
      if ((text.startsWith('{') && text.endsWith('}')) ||
          (text.startsWith('[') && text.endsWith(']'))) {
        try {
          return _jarDiagnosticText(jsonDecode(text));
        } catch (_) {
          // Keep the original diagnostic text for provider matching.
        }
      }
      return text;
    }
    if (value is List) {
      return value
          .map(_jarDiagnosticText)
          .where((text) => text.isNotEmpty)
          .join(' ');
    }
    if (value is! Map) return '';
    final fields = <String>[];
    for (final field in value.values) {
      if (field is String || field is Map || field is List) {
        fields.add(_jarDiagnosticText(field));
      }
    }
    return fields.where((field) => field.isNotEmpty).join(' ');
  }

  static String _safeResultShape(dynamic value, {int depth = 0}) {
    if (depth >= 2) return value.runtimeType.toString();
    if (value is Map) {
      final entries = value.entries.take(20).map((entry) {
        if (depth == 0 && entry.key == 'data' && entry.value is String) {
          return 'data:${_safeJsonStringSummary('${entry.value}')}';
        }
        return '${entry.key}:${_safeResultShape(entry.value, depth: depth + 1)}';
      });
      return '{${entries.join(',')}}';
    }
    if (value is List) {
      return '[${value.take(5).map((item) => _safeResultShape(item, depth: depth + 1)).join(',')}]';
    }
    return value.runtimeType.toString();
  }

  static String _safeJsonStringSummary(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'String(empty)';
    if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) {
      return 'String(len=${trimmed.length})';
    }
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map) {
        final keys = decoded.keys.take(12).map((k) => '$k').join(',');
        final rawUrl = decoded['url'];
        final urlKind = rawUrl == null
            ? 'none'
            : rawUrl is List
                ? 'list(${rawUrl.length})'
                : rawUrl is String
                    ? _classifySafeUrlKind(rawUrl)
                    : rawUrl.runtimeType.toString();
        final parseVal = decoded['parse'];
        return 'JsonMap(keys=[$keys],urlKind=$urlKind${parseVal != null ? ',parse=$parseVal' : ''})';
      }
      if (decoded is List) return 'JsonList(len=${decoded.length})';
    } catch (_) {}
    return 'String(len=${trimmed.length})';
  }

  static String _classifySafeUrlKind(String url) {
    final u = url.trim();
    if (u.isEmpty) return 'empty';
    final lower = u.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      final scheme = Uri.tryParse(u)?.host.isNotEmpty == true ? 'http' : 'http_malformed';
      return scheme;
    }
    if (lower.startsWith('toast://')) return 'toast';
    if (lower.startsWith('push://')) return 'push';
    if (NetdiskShareResolver.tryDecodeNetdiskToken(u) != null) return 'netdisk_token';
    return 'other(len=${u.length})';
  }

  static String diagnosticText(dynamic result) => _jarDiagnosticText(result);
  static Future<dynamic> executeDrpyLocal(Map<String, dynamic> step) => NeutralDrpyLocalHelper.execute(step);
}
