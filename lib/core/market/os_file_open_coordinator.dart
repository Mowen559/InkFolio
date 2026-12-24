import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../presentation/components/unified_import_sheet.dart';
import '../../presentation/pages/rules/hiker_file_import_helper.dart';
import '../../presentation/pages/sync/appearance_skin_sections.dart';
import '../import/desktop_file_drop_bridge.dart';
import '../browser/browser_app_launcher.dart';
import '../player/audio_service.dart';
import '../player/lyrics/lyric_match_engine.dart';
import 'os_local_reader_open_helper.dart';
import 'rule_import_service.dart';

/// 跨终端操作系统「打开方式」文件路由与冷启动防竞态协调器。
class OsFileOpenCoordinator {
  static final OsFileOpenCoordinator instance = OsFileOpenCoordinator();

  static const Set<String> _ruleOrArchiveExts = {
    '.hkzip', '.hiker', '.hkpkg', '.dcbackup', '.dcskin', '.dcapp', '.dcsnap', '.zip', '.json', '.txt', '.db', '.py', '.m3u', '.m3u8',
  };

  static const Set<String> _videoExts = {
    '.mp4', '.mkv', '.webm', '.mov', '.avi', '.flv', '.ts', '.m3u8',
  };

  static const Set<String> _audioExts = {
    '.mp3', '.flac', '.aac', '.m4a', '.wav', '.ogg', '.opus',
  };

  static const Set<String> _bookExts = {'.epub'};
  static const Set<String> _comicExts = {'.cbz'};
  static const Set<String> _lyricExts = {'.lrc'};

  final List<String> _pendingPaths = [];
  final List<String> _pendingUrls = [];
  GlobalKey<NavigatorState>? _navigatorKey;
  bool _draining = false;

  @visibleForTesting
  Future<void> Function(AudioTrack track)? playAudioOverride;
  @visibleForTesting
  Future<void> Function(String route, Object? args)? pushNamedOverride;
  @visibleForTesting
  void Function(String lrc, {String? sourceLabel})? applyLyricOverride;
  @visibleForTesting
  Future<bool> Function(BuildContext context, String rawJson, String fileName)? dcSkinImportOverride;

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
        _videoExts.any(lower.endsWith) ||
        _audioExts.any(lower.endsWith) ||
        _bookExts.any(lower.endsWith) ||
        _comicExts.any(lower.endsWith) ||
        _lyricExts.any(lower.endsWith) ||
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

  static bool isVideoPath(String path) => _videoExts.any(path.toLowerCase().endsWith);
  static bool isAudioPath(String path) => _audioExts.any(path.toLowerCase().endsWith);
  static bool isMediaPath(String path) => isVideoPath(path) || isAudioPath(path);

  void enqueueLaunchArgs(List<String> args, {bool verifyExists = true}) {
    final httpUrl = BrowserAppLauncher.extractHttpUrlFromArgs(args);
    if (httpUrl != null) {
      enqueueIncomingUrl(httpUrl);
      return;
    }
    final path = extractLaunchFilePath(args, verifyExists: verifyExists);
    if (path != null) enqueueFilePath(path);
  }

  void enqueueIncomingUrl(String? rawUrl) {
    if (!BrowserAppLauncher.isHttpUrl(rawUrl)) return;
    final clean = rawUrl!.trim();
    if (!_pendingUrls.contains(clean)) _pendingUrls.add(clean);
    _scheduleDrain();
  }

  void enqueueFilePath(String? rawPath) {
    final normalized = normalizeLaunchArg(rawPath);
    if (normalized == null) return;
    if (!_pendingPaths.contains(normalized)) _pendingPaths.add(normalized);
    _scheduleDrain();
  }

  void markUiReady(GlobalKey<NavigatorState> navigatorKey) {
    _navigatorKey = navigatorKey;
    DesktopFileDropBridge.instance.attach(navigatorKey);
    _scheduleDrain();
  }

  void _scheduleDrain() {
    final ctx = _navigatorKey?.currentContext;
    if (ctx == null || _draining || (_pendingPaths.isEmpty && _pendingUrls.isEmpty)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_drainQueue()));
  }

  Future<void> _drainQueue() async {
    if (_draining) return;
    _draining = true;
    try {
      while (_pendingUrls.isNotEmpty) {
        final ctx = _navigatorKey?.currentContext;
        if (ctx == null || !ctx.mounted) break;
        final nextUrl = _pendingUrls.removeAt(0);
        await BrowserAppLauncher.openUrl(ctx, nextUrl);
      }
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

  Future<void> _dispatchRoute(String route, Object? args) async {
    if (pushNamedOverride != null) {
      await pushNamedOverride!(route, args);
      return;
    }
    _navigatorKey?.currentState?.pushNamed(route, arguments: args);
  }

  @visibleForTesting
  Future<void> dispatchFileForTesting(BuildContext context, String filePath) =>
      _dispatchSingleFile(context, filePath);

  Future<void> _dispatchSingleFile(BuildContext context, String filePath) async {
    if (!File(filePath).existsSync()) return;
    final lower = filePath.toLowerCase();

    if (isAudioPath(lower)) {
      final track = AudioTrack(
        id: 'local_${filePath.hashCode}',
        title: p.basenameWithoutExtension(filePath),
        artist: '本地音频',
        url: filePath,
      );
      if (playAudioOverride != null) {
        await playAudioOverride!(track);
      } else {
        await AudioService.instance.playTrack(track, playlist: [track]);
      }
      await _dispatchRoute('/audio_stage', null);
      return;
    }

    if (lower.endsWith('.py') || lower.endsWith('.m3u') || _isLiveM3u8Playlist(filePath, lower)) {
      if (!context.mounted) return;
      await UnifiedImportSheet.show(
        context,
        initialFilePaths: [filePath],
        onReloadRules: () async => RuleImportService.changeNotifier.notifyRuleChanged(),
        onOpenRule: (rule) => RuleImportService.changeNotifier.requestOpenRule(rule),
      );
      return;
    }

    if (isVideoPath(lower)) {
      await _dispatchRoute('/player', {
        'videoUrl': filePath,
        'title': p.basenameWithoutExtension(filePath),
      });
      return;
    }

    if (lower.endsWith('.lrc')) {
      final lrc = await LyricMatchEngine.readLrcFileWithEncodingFallback(filePath);
      if (lrc != null && lrc.trim().isNotEmpty) {
        if (applyLyricOverride != null) {
          applyLyricOverride!(lrc, sourceLabel: '本地 LRC 文件');
        } else {
          AudioService.instance.setLyric(lrc, sourceLabel: '本地 LRC 文件');
        }
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text('已加载本地歌词：${p.basename(filePath)}')),
          );
        }
      }
      return;
    }

    if (lower.endsWith('.epub')) {
      final payload = await OsLocalReaderOpenHelper.parseEpubFile(filePath);
      if (payload != null) {
        await _dispatchRoute('/novel_reader', {
          'bookTitle': payload.bookTitle,
          'chapterTitle': payload.chapters.first['title'],
          'content': payload.chapters.first['content'],
          'chapters': payload.chapters,
          'initialIndex': 0,
        });
      }
      return;
    }

    if (lower.endsWith('.cbz')) {
      final payload = await OsLocalReaderOpenHelper.extractCbzFile(filePath);
      if (payload != null) {
        await _dispatchRoute('/comic_reader', {
          'comicTitle': payload.comicTitle,
          'episodeTitle': '第 1 话',
          'images': payload.imagePaths,
          'episodes': const [],
          'initialIndex': 0,
        });
      }
      return;
    }

    if (lower.endsWith('.txt')) {
      final payload = await OsLocalReaderOpenHelper.parseTxtFile(filePath);
      if (payload != null) {
        await _dispatchRoute('/novel_reader', {
          'bookTitle': payload.bookTitle,
          'chapterTitle': payload.chapters.first['title'],
          'content': payload.chapters.first['content'],
          'chapters': payload.chapters,
          'initialIndex': 0,
        });
        return;
      }
    }

    if (lower.endsWith('.dcskin')) {
      final rawJson = File(filePath).readAsStringSync();
      if (!context.mounted) return;
      if (dcSkinImportOverride != null) {
        await dcSkinImportOverride!(context, rawJson, p.basename(filePath));
      } else {
        await showDcSkinPreviewAndConfirmDialog(context, rawJson: rawJson, fileName: p.basename(filePath));
      }
      return;
    }

    if (!context.mounted) return;
    await HikerFileImportHelper.importFileFromPath(
      context,
      filePath,
      onImported: () async => RuleImportService.changeNotifier.notifyRuleChanged(),
      onOpenRule: (rule) => RuleImportService.changeNotifier.requestOpenRule(rule),
    );
  }

  static bool _isLiveM3u8Playlist(String filePath, String lower) {
    if (!lower.endsWith('.m3u8')) return false;
    try {
      final raf = File(filePath).openSync();
      try {
        final head = raf.readSync(4096);
        final text = String.fromCharCodes(head);
        if (!text.contains('#EXTM3U')) return false;
        if (text.contains('#EXT-X-TARGETDURATION') ||
            text.contains('#EXT-X-STREAM-INF') ||
            text.contains('#EXT-X-ENDLIST')) {
          return false;
        }
        return text.contains('group-title=') || text.contains('tvg-id=') || text.contains('#EXTINF:');
      } finally {
        raf.closeSync();
      }
    } catch (_) {
      return false;
    }
  }
}
