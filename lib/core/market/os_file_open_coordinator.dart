import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../presentation/pages/rules/hiker_file_import_helper.dart';
import 'rule_import_service.dart';

/// 跨终端操作系统「打开方式」文件路由与冷启动防竞态协调器。
class OsFileOpenCoordinator {
  static final OsFileOpenCoordinator instance = OsFileOpenCoordinator();

  static const Set<String> _ruleOrArchiveExts = {
    '.hkzip', '.hiker', '.hkpkg', '.dcbackup', '.dcskin', '.dcapp', '.dcsnap', '.zip', '.json', '.txt', '.db',
  };

  static const Set<String> _mediaExts = {
    '.mp4', '.mkv', '.webm', '.mov', '.avi', '.flv', '.ts', '.m3u8', '.mp3', '.flac', '.aac', '.m4a', '.wav', '.ogg',
  };

  final List<String> _pendingPaths = [];
  GlobalKey<NavigatorState>? _navigatorKey;
  bool _draining = false;

  static String? normalizeLaunchArg(String? raw) {
    if (raw == null) return null;
    var trimmed = raw.trim();
    if (trimmed.length >= 2 &&
        ((trimmed.startsWith('"') && trimmed.endsWith('"')) || (trimmed.startsWith("'") && trimmed.endsWith("'")))) {
      trimmed = trimmed.substring(1, trimmed.length - 1).trim();
    }
    if (trimmed.isEmpty || trimmed.startsWith('-') || trimmed.startsWith('deepcloud:')) return null;
    if (trimmed.toLowerCase().startsWith('file://')) {
      final parsed = Uri.tryParse(trimmed);
      if (parsed == null) return null;
      try {
        trimmed = parsed.toFilePath();
      } catch (_) {
        return null;
      }
    }
    final lower = trimmed.toLowerCase();
    final isSupported = _ruleOrArchiveExts.any(lower.endsWith) ||
        _mediaExts.any(lower.endsWith) ||
        lower.endsWith('.hk小程序.zip') ||
        lower.endsWith('.hk合集.zip');
    return isSupported ? trimmed : null;
  }

  static String? extractLaunchFilePath(List<String> args, {bool verifyExists = true}) {
    for (final raw in args) {
      final normalized = normalizeLaunchArg(raw);
      if (normalized == null) continue;
      if (!verifyExists) return normalized;
      try {
        if (File(normalized).existsSync()) return normalized;
      } catch (_) {}
    }
    return null;
  }

  static bool isMediaPath(String path) {
    final lower = path.toLowerCase();
    return _mediaExts.any(lower.endsWith);
  }

  void enqueueLaunchArgs(List<String> args, {bool verifyExists = true}) {
    final path = extractLaunchFilePath(args, verifyExists: verifyExists);
    if (path != null) enqueueFilePath(path);
  }

  void enqueueFilePath(String? rawPath) {
    final normalized = normalizeLaunchArg(rawPath);
    if (normalized == null) return;
    if (!_pendingPaths.contains(normalized)) _pendingPaths.add(normalized);
    _scheduleDrain();
  }

  void markUiReady(GlobalKey<NavigatorState> navigatorKey) {
    _navigatorKey = navigatorKey;
    _scheduleDrain();
  }

  void _scheduleDrain() {
    final ctx = _navigatorKey?.currentContext;
    if (ctx == null || _draining || _pendingPaths.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_drainQueue()));
  }

  Future<void> _drainQueue() async {
    if (_draining) return;
    _draining = true;
    try {
      while (_pendingPaths.isNotEmpty) {
        final ctx = _navigatorKey?.currentContext;
        if (ctx == null || !ctx.mounted) break;
        final nextPath = _pendingPaths.removeAt(0);
        await _dispatchSingleFile(ctx, nextPath);
      }
    } finally {
      _draining = false;
    }
  }

  Future<void> _dispatchSingleFile(BuildContext context, String filePath) async {
    if (!File(filePath).existsSync()) return;
    if (isMediaPath(filePath)) {
      _navigatorKey?.currentState?.pushNamed('/player', arguments: {
        'videoUrl': filePath,
        'title': p.basenameWithoutExtension(filePath),
      });
      return;
    }
    await HikerFileImportHelper.importFileFromPath(
      context,
      filePath,
      onImported: () async => RuleImportService.changeNotifier.notifyRuleChanged(),
      onOpenRule: (rule) => RuleImportService.changeNotifier.requestOpenRule(rule),
    );
  }
}
