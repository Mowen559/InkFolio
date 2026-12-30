import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../download/download_service.dart';
import '../player/external_playback_fallback.dart';
import 'dsl_action_executor.dart';
import 'dsl_action_primitives_helper.dart';
import 'dsl_hiker_interop_helper.dart';
import 'dsl_host_bridge.dart';
import 'dsl_isolate_executor.dart';
import 'dsl_state_ops_helper.dart';

/// 补齐 Flutter 端与共享 `schema.js` 对齐的 5 个顶层动作：
/// `authChallenge`、`openReader`、`enqueueDownload`、`openCloudShare`、`openExternal`
class DslExtraActionsHelper {
  DslExtraActionsHelper._();

  @visibleForTesting
  static Future<bool> Function(String url)? debugExternalOpenOverride;

  @visibleForTesting
  static Future<void> Function(Map<String, dynamic> task)?
      debugEnqueueDownloadOverride;

  static const Set<String> supportedTypes = {
    'authChallenge',
    'openReader',
    'enqueueDownload',
    'openCloudShare',
    'openExternal',
    'slotInvoke',
  };

  static bool supports(String actionType) => supportedTypes.contains(actionType);

  static Future<Map<String, dynamic>> dispatch({
    required String actionType,
    required Map<String, dynamic> rawAct,
    required Map<String, dynamic> act,
    required DeepAppPackage pkg,
    required Map<String, dynamic> workingState,
    required Map<String, dynamic> route,
    required Map<String, dynamic> form,
    required DslIsolateExecutor pipelineExecutor,
    required void Function(Map<String, dynamic>) onStateUpdated,
    required DslNestedActionsRunner runNestedActions,
    Future<bool> Function(String url, String ua)? onAuthChallenge,
    CancelToken? cancelToken,
    BuildContext? uiContext,
  }) async {
    switch (actionType) {
      case 'authChallenge':
        return _handleAuthChallenge(
          act: act,
          pkg: pkg,
          workingState: workingState,
          route: route,
          form: form,
          pipelineExecutor: pipelineExecutor,
          onStateUpdated: onStateUpdated,
          onAuthChallenge: onAuthChallenge,
          cancelToken: cancelToken,
        );
      case 'openReader':
        _handleOpenReader(act: act, pkg: pkg, uiContext: uiContext);
        return workingState;
      case 'enqueueDownload':
        return _handleEnqueueDownload(
          rawAct: rawAct,
          act: act,
          pkg: pkg,
          workingState: workingState,
          onStateUpdated: onStateUpdated,
          runNestedActions: runNestedActions,
          uiContext: uiContext,
        );
      case 'openCloudShare':
        await _handleOpenCloudShare(act: act, uiContext: uiContext);
        return workingState;
      case 'openExternal':
        await _handleOpenExternal(act: act, uiContext: uiContext);
        return workingState;
      case 'slotInvoke':
        return _handleSlotInvoke(
          rawAct: rawAct,
          act: act,
          workingState: workingState,
          onStateUpdated: onStateUpdated,
          runNestedActions: runNestedActions,
        );
      default:
        return workingState;
    }
  }

  static Future<Map<String, dynamic>> _handleSlotInvoke({
    required Map<String, dynamic> rawAct,
    required Map<String, dynamic> act,
    required Map<String, dynamic> workingState,
    required void Function(Map<String, dynamic>) onStateUpdated,
    required DslNestedActionsRunner runNestedActions,
  }) async {
    final slotId = '${act['slotId'] ?? act['slot'] ?? ''}'.trim();
    final pluginId = '${act['pluginId'] ?? ''}'.trim();
    final method = '${act['method'] ?? ''}'.trim();
    if (method.isEmpty || (slotId.isEmpty && pluginId.isEmpty)) return workingState;
    final params = act['params'] is Map ? Map<String, dynamic>.from(act['params'] as Map) : const <String, dynamic>{};
    final timeoutMs = int.tryParse('${act['timeoutMs'] ?? 8000}') ?? 8000;
    final res = await DslStateOpsHelper.invokeSlotPlugin(
      slotId: slotId,
      pluginId: pluginId,
      method: method,
      params: params,
      timeoutMs: timeoutMs,
    );
    if (res.ok) {
      final assignTo = '${act['assignTo'] ?? ''}'.trim();
      if (assignTo.isEmpty) return workingState;
      final next = DslActionExecutor.writeStatePath(workingState, assignTo, res.data);
      onStateUpdated(next);
      return next;
    }
    final rawFb = rawAct['fallback'] ?? rawAct['onError'];
    if (rawFb is List && rawFb.isNotEmpty) {
      final fbActs = rawFb.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      return runNestedActions(
        fbActs,
        workingState,
        extraEvent: {'error': res.error ?? 'SLOT_INVOKE_FAILED', 'timedOut': res.timedOut},
      );
    }
    final errorTo = '${act['errorTo'] ?? ''}'.trim();
    if (errorTo.isNotEmpty) {
      final next = DslActionExecutor.writeStatePath(workingState, errorTo, res.error ?? 'SLOT_INVOKE_FAILED');
      onStateUpdated(next);
      return next;
    }
    return workingState;
  }

  static Future<Map<String, dynamic>> _handleAuthChallenge({
    required Map<String, dynamic> act,
    required DeepAppPackage pkg,
    required Map<String, dynamic> workingState,
    required Map<String, dynamic> route,
    required Map<String, dynamic> form,
    required DslIsolateExecutor pipelineExecutor,
    required void Function(Map<String, dynamic>) onStateUpdated,
    Future<bool> Function(String url, String ua)? onAuthChallenge,
    CancelToken? cancelToken,
  }) async {
    final url = '${act['url'] ?? ''}'.trim();
    if (url.isEmpty || onAuthChallenge == null) return workingState;
    final ok = await onAuthChallenge(url, '${act['ua'] ?? ''}'.trim());
    final replay = '${act['replayPipeline'] ?? ''}'.trim();
    if (!ok || replay.isEmpty) return workingState;

    pipelineExecutor.evictPipelineCache(pkg.id, replay);
    final outcome = await pipelineExecutor.execute(
      pkg,
      replay,
      {
        'state': workingState,
        'route': route,
        'form': form,
        'params': act['params'] is Map ? act['params'] : const {},
      },
      cancelToken: cancelToken,
      bypassCache: true,
    );
    final assignTo = '${act['assignTo'] ?? ''}'.trim();
    if (assignTo.isEmpty) return workingState;
    final next = DslActionExecutor.writeStatePath(workingState, assignTo, outcome.data);
    onStateUpdated(next);
    return next;
  }

  static void _handleOpenReader({
    required Map<String, dynamic> act,
    required DeepAppPackage pkg,
    BuildContext? uiContext,
  }) {
    if (uiContext == null || !uiContext.mounted) return;
    final readerType = '${act['readerType'] ?? 'novel'}'.trim().toLowerCase();
    final title = '${act['title'] ?? pkg.name}'.trim();
    final url = '${act['url'] ?? ''}'.trim();
    if (readerType == 'comic') {
      final rawImages = act['images'] is List
          ? (act['images'] as List).map((e) => '$e').where((s) => s.isNotEmpty).toList()
          : (url.isNotEmpty ? <String>[url] : const <String>[]);
      Navigator.of(uiContext).pushNamed(
        '/comic_reader',
        arguments: <String, dynamic>{
          'comicTitle': title,
          'episodeTitle': '${act['episodeTitle'] ?? ''}',
          'images': rawImages,
          'episodes': act['episodes'] is List ? act['episodes'] : const [],
          'initialIndex': int.tryParse('${act['initialIndex'] ?? 0}') ?? 0,
          'detailUrl': url.isNotEmpty ? url : null,
        },
      );
      return;
    }
    Navigator.of(uiContext).pushNamed(
      '/novel_reader',
      arguments: <String, dynamic>{
        'bookTitle': title,
        'chapterTitle': '${act['chapterTitle'] ?? ''}',
        'content': '${act['content'] ?? ''}',
        'chapters': act['chapters'] is List ? act['chapters'] : const [],
        'initialIndex': int.tryParse('${act['initialIndex'] ?? 0}') ?? 0,
        'detailUrl': url.isNotEmpty ? url : null,
      },
    );
  }

  static Future<Map<String, dynamic>> _handleEnqueueDownload({
    required Map<String, dynamic> rawAct,
    required Map<String, dynamic> act,
    required DeepAppPackage pkg,
    required Map<String, dynamic> workingState,
    required void Function(Map<String, dynamic>) onStateUpdated,
    required DslNestedActionsRunner runNestedActions,
    BuildContext? uiContext,
  }) async {
    final url = '${act['url'] ?? ''}'.trim();
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      if (uiContext != null && uiContext.mounted) {
        ScaffoldMessenger.maybeOf(uiContext)?.showSnackBar(
          const SnackBar(content: Text('仅支持下载 http/https 地址')),
        );
      }
      return workingState;
    }

    final title = '${act['title'] ?? act['filename'] ?? pkg.name}'.trim();
    final episodeTitle = '${act['episodeTitle'] ?? title}'.trim();
    final headers = DslHikerInteropHelper.coerceHeaderMap(act['headers']);
    final taskId = 'dsl_${pkg.id}_${DateTime.now().microsecondsSinceEpoch}';
    try {
      final override = debugEnqueueDownloadOverride;
      if (override != null) {
        await override({
          'id': taskId,
          'url': url,
          'title': title,
          'episodeTitle': episodeTitle,
          'headers': headers,
          'mediaType': act['mediaType']?.toString(),
        });
      } else {
        await DownloadService.instance.enqueueTask(
          id: taskId,
          ruleTitle: pkg.name,
          seriesTitle: title,
          episodeTitle: episodeTitle,
          videoUrl: url,
          mediaType: act['mediaType']?.toString(),
          headers: headers,
        );
      }
      var next = workingState;
      final assignTo = '${act['assignTo'] ?? ''}'.trim();
      if (assignTo.isNotEmpty) {
        next = DslActionExecutor.writeStatePath(
          next,
          assignTo,
          {'id': taskId, 'url': url, 'title': title, 'status': 'pending'},
        );
        onStateUpdated(next);
      }
      if (uiContext != null && uiContext.mounted) {
        ScaffoldMessenger.maybeOf(uiContext)?.showSnackBar(
          SnackBar(content: Text('已加入下载队列：$title')),
        );
      }
      return next;
    } catch (e) {
      final errMsg = '$e';
      if (rawAct['onError'] is List && (rawAct['onError'] as List).isNotEmpty) {
        final errActs = (rawAct['onError'] as List)
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
        return runNestedActions(errActs, workingState, extraEvent: {'error': errMsg});
      }
      if (uiContext != null && uiContext.mounted) {
        ScaffoldMessenger.maybeOf(uiContext)?.showSnackBar(
          SnackBar(content: Text('下载入队失败：$errMsg')),
        );
      }
      return workingState;
    }
  }

  static Future<void> _handleOpenCloudShare({
    required Map<String, dynamic> act,
    BuildContext? uiContext,
  }) async {
    final url = '${act['url'] ?? ''}'.trim();
    if (url.isEmpty) return;
    final uri = Uri.tryParse(url);
    if (uiContext != null &&
        uiContext.mounted &&
        uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https')) {
      await DslHostBridge.handleOpenHost(uiContext, 'openBrowser', params: {'url': url});
      return;
    }
    await _openExternalSafe(url, uiContext);
  }

  static Future<void> _handleOpenExternal({
    required Map<String, dynamic> act,
    BuildContext? uiContext,
  }) async {
    final url = '${act['url'] ?? ''}'.trim();
    if (url.isEmpty) return;
    await _openExternalSafe(url, uiContext);
  }

  static Future<void> _openExternalSafe(String url, BuildContext? uiContext) async {
    final override = debugExternalOpenOverride;
    final opened = override != null
        ? await override(url)
        : await ExternalPlaybackFallback.open(url: url);
    if (!opened && uiContext != null && uiContext.mounted) {
      ScaffoldMessenger.maybeOf(uiContext)?.showSnackBar(
        const SnackBar(content: Text('无法使用外部应用打开该链接')),
      );
    }
  }
}
