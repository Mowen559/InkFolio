import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../workbench/code_environment_config.dart';
import 'runtime_env_detector_service.dart';

/// 开源 BT Tracker 列表读写、去重保存与订阅拉取仓库
class MagnetTrackerStore {
  MagnetTrackerStore._();

  static final RegExp _schemeRe = RegExp(r'^(?:udp|http|https|ws|wss)://', caseSensitive: false);

  static File _trackerFile(Directory? sandboxRootOverride) {
    final root = sandboxRootOverride?.path ?? EngineFileSystemBridge.persistentRootDirectory ?? Directory.systemTemp.path;
    return File(p.join(root, 'runtimes', 'magnet', 'trackers.txt'));
  }

  static List<String> parseLines(String raw) => raw
      .split(RegExp(r'\r?\n'))
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty && !l.startsWith('#') && _schemeRe.hasMatch(l))
      .toSet()
      .toList();

  static Future<Map<String, dynamic>> readTrackers({Directory? sandboxRootOverride}) async {
    final file = _trackerFile(sandboxRootOverride);
    if (!await file.exists()) {
      final cfg = await CodeEnvironmentConfig.load();
      return {'ok': true, 'count': cfg.trackerCount, 'text': '', 'lines': const <String>[]};
    }
    final raw = await file.readAsString();
    final list = parseLines(raw);
    return {'ok': true, 'count': list.length, 'text': list.join('\n'), 'lines': list};
  }

  static Future<Map<String, dynamic>> saveTrackers({
    required String rawText,
    Directory? sandboxRootOverride,
  }) async {
    final trackers = parseLines(rawText);
    final file = _trackerFile(sandboxRootOverride);
    if (!await file.parent.exists()) await file.parent.create(recursive: true);
    await file.writeAsString(trackers.isEmpty ? '' : '${trackers.join('\n')}\n', flush: true);
    final current = await CodeEnvironmentConfig.load();
    final next = current.copyWith(trackerCount: trackers.length);
    await CodeEnvironmentConfig.save(next);
    final probed = await RuntimeEnvDetectorService.probeMagnet(config: next);
    return {
      'ok': true,
      'count': trackers.length,
      'text': trackers.join('\n'),
      'item': probed.toJson(),
      'message': '已保存 ${trackers.length} 个 Tracker 加速节点',
    };
  }

  static Future<Map<String, dynamic>> seedTrackers({
    required List<String> trackers,
    Directory? sandboxRootOverride,
  }) async {
    final clean = trackers.map((e) => e.trim()).where((e) => e.isNotEmpty && _schemeRe.hasMatch(e)).toSet().toList();
    if (clean.isEmpty) return {'ok': false, 'count': 0};
    final file = _trackerFile(sandboxRootOverride);
    final current = await CodeEnvironmentConfig.load();
    if (await file.exists() && current.trackerCount > 0) {
      return {'ok': true, 'count': current.trackerCount, 'seeded': false};
    }
    if (!await file.parent.exists()) await file.parent.create(recursive: true);
    await file.writeAsString('${clean.join('\n')}\n', flush: true);
    final next = current.copyWith(trackerCount: clean.length);
    await CodeEnvironmentConfig.save(next);
    return {'ok': true, 'count': clean.length, 'seeded': true};
  }

  static Future<Map<String, dynamic>> updateTrackers({
    required String url,
    Dio? dio,
    Directory? sandboxRootOverride,
    ValueNotifier<RuntimeDownloadProgress?>? progressNotifier,
  }) async {
    final cleanUrl = url.trim();
    if (!cleanUrl.startsWith('http://') && !cleanUrl.startsWith('https://')) {
      return {'ok': false, 'message': '请填写有效的 Tracker 订阅地址 (http/https)'};
    }
    final client = dio ?? Dio(BaseOptions(connectTimeout: const Duration(seconds: 30), receiveTimeout: const Duration(seconds: 60)));
    progressNotifier?.value = const RuntimeDownloadProgress(
      runtimeId: 'trackers',
      label: 'Tracker 列表',
      receivedBytes: 0,
      totalBytes: -1,
      phase: '正在更新',
    );
    try {
      final resp = await client.get<String>(
        cleanUrl,
        options: Options(responseType: ResponseType.plain, followRedirects: true, receiveTimeout: const Duration(seconds: 60)),
        onReceiveProgress: (received, total) {
          progressNotifier?.value = RuntimeDownloadProgress(
            runtimeId: 'trackers',
            label: 'Tracker 列表',
            receivedBytes: received,
            totalBytes: total,
            phase: '正在更新',
          );
        },
      );
      final trackers = parseLines(resp.data ?? '');
      if (trackers.isEmpty) {
        return {'ok': false, 'message': '订阅返回中未解析到有效的 Tracker 节点'};
      }
      final saved = await saveTrackers(rawText: trackers.join('\n'), sandboxRootOverride: sandboxRootOverride);
      return {...saved, 'message': '已更新 ${trackers.length} 个 Tracker 加速节点'};
    } catch (e) {
      return {'ok': false, 'message': '拉取 Tracker 列表失败: $e'};
    } finally {
      if (progressNotifier != null) progressNotifier.value = null;
    }
  }
}
