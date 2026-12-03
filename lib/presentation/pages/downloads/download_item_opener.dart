import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../../core/audio/audio_service.dart';
import '../../../core/download/download_service.dart';
import '../../../core/player/local_media_proxy_service.dart';
import '../../../core/player/player_launch_guard.dart';
import '../../../core/router/hiker_media_router.dart';
import '../comic_reader_page.dart';
import '../novel_reader_page.dart';
import '../player_page.dart';
import '../txt_reader_page.dart';

/// 离线已缓存资源跨品类回放与本地文件夹直达打开器
class DownloadItemOpener {
  DownloadItemOpener._();
  static final Set<String> _openingLiveStreams = {};

  static void _toast(BuildContext context, String msg) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// 对未下载完的视频任务启动本地边下边播
  static Future<void> streamWhileDownloading(
    BuildContext context,
    Map<String, dynamic> task,
  ) async {
    final id = task['id'] as String;
    if (!_openingLiveStreams.add(id)) return;
    final seriesTitle = task['series_title'] as String? ?? '未知视频';
    final episodeTitle = task['episode_title'] as String? ?? '';
    final fullTitle = episodeTitle.isNotEmpty ? '$seriesTitle - $episodeTitle' : seriesTitle;

    try {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        const SnackBar(content: Text('正在准备边下边播流...'), duration: Duration(seconds: 2)),
      );
      final proxyUrl = await DownloadService.instance.prepareStreamablePlayUrl(id);
      if (!context.mounted) return;
      messenger?.hideCurrentSnackBar();
      if (proxyUrl == null || proxyUrl.isEmpty) {
        _toast(context, '暂未就绪边下边播流，请稍等缓冲后重试');
        return;
      }

      PlayerLaunchGuard.pushVideoPlayerRoute(
        context,
        MaterialPageRoute(
          builder: (_) => PlayerPage(
            videoUrl: proxyUrl,
            title: '$fullTitle (边下边播)',
            ruleTitle: task['rule_title'] as String?,
          ),
        ),
      );
    } finally {
      _openingLiveStreams.remove(id);
    }
  }

  /// 按媒体类型智能打开已完成离线文件（视频 / 音乐 / 听书 / 小说 / 图片）
  static Future<void> openCompleted(
    BuildContext context,
    Map<String, dynamic> task,
    DownloadMediaType type, {
    List<Map<String, String>>? seriesEpisodes,
    int initialEpisodeIndex = 0,
  }) async {
    final localPath = task['local_path']?.toString() ?? '';
    if (localPath.isEmpty || !File(localPath).existsSync()) {
      _toast(context, '本地离线文件缺失或已被移动');
      return;
    }

    final seriesTitle = task['series_title']?.toString() ?? '未知作品';
    final episodeTitle = task['episode_title']?.toString() ?? '';
    final fullTitle = episodeTitle.isNotEmpty ? '$seriesTitle - $episodeTitle' : seriesTitle;
    final ruleTitle = task['rule_title']?.toString() ?? '';

    switch (type) {
      case DownloadMediaType.music:
      case DownloadMediaType.audiobook:
        final track = AudioTrack(
          id: task['id'].toString(),
          title: episodeTitle.isNotEmpty ? episodeTitle : seriesTitle,
          artist: ruleTitle.isNotEmpty ? ruleTitle : '本地离线',
          album: seriesTitle,
          url: Uri.file(localPath).toString(),
          ruleTitle: ruleTitle,
          isAudiobook: type == DownloadMediaType.audiobook,
        );
        if (context.mounted) {
          HikerMediaRouter.openAudio(context, track);
        }
        return;

      case DownloadMediaType.novel:
        final taskDir = File(localPath).parent;
        final chaptersFile = File(p.join(taskDir.path, 'chapters.json'));
        if (chaptersFile.existsSync()) {
          try {
            final list = (jsonDecode(await chaptersFile.readAsString()) as List)
                .cast<Map<String, dynamic>>();
            if (list.isNotEmpty) {
              final chapters = <Map<String, dynamic>>[];
              for (final ch in list) {
                final f = File(p.join(taskDir.path, ch['file'].toString()));
                final text = f.existsSync() ? await f.readAsString() : '';
                chapters.add({
                  'title': ch['title']?.toString() ?? '章节',
                  'url': '',
                  'content': text,
                });
              }
              if (context.mounted) {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => NovelReaderPage(
                      bookTitle: seriesTitle,
                      chapterTitle: chapters.first['title'].toString(),
                      initialContent: chapters.first['content'].toString(),
                      chapters: chapters,
                    ),
                  ),
                );
              }
              return;
            }
          } catch (_) {}
        }
        if (context.mounted) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => TxtReaderPage(title: seriesTitle, filePath: localPath),
            ),
          );
        }
        return;

      case DownloadMediaType.image:
        List<String> images = [Uri.file(localPath).toString()];
        if (p.basename(localPath) == 'manifest.json') {
          try {
            final dir = File(localPath).parent;
            final data = jsonDecode(await File(localPath).readAsString()) as Map;
            final rawImgs = (data['images'] as List?) ?? const [];
            images = rawImgs
                .map((n) => File(p.join(dir.path, n.toString())))
                .where((f) => f.existsSync())
                .map((f) => Uri.file(f.path).toString())
                .toList();
          } catch (_) {}
        }
        if (context.mounted && images.isNotEmpty) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ComicReaderPage(
                comicTitle: seriesTitle,
                episodeTitle: episodeTitle,
                images: images,
              ),
            ),
          );
        }
        return;

      case DownloadMediaType.video:
      case DownloadMediaType.other:
        final safeIdx = (seriesEpisodes != null && seriesEpisodes.isNotEmpty)
            ? initialEpisodeIndex.clamp(0, seriesEpisodes.length - 1)
            : 0;
        String playTarget = 'file://$localPath';
        if (localPath.toLowerCase().endsWith('.m3u8')) {
          final port = await LocalMediaProxyService.instance.start();
          final taskId = task['id']?.toString() ?? '';
          if (taskId.isNotEmpty) {
            playTarget = 'http://127.0.0.1:$port/download-live/${Uri.encodeComponent(taskId)}/offline/index.m3u8';
          }
        }
        if (!context.mounted) return;
        PlayerLaunchGuard.pushVideoPlayerRoute(
          context,
          MaterialPageRoute(
            builder: (_) => PlayerPage(
              videoUrl: playTarget,
              title: fullTitle,
              seriesTitle: seriesTitle,
              ruleTitle: ruleTitle,
              episodes: (seriesEpisodes != null && seriesEpisodes.isNotEmpty) ? seriesEpisodes : null,
              initialEpisodeIndex: safeIdx,
            ),
          ),
        );
    }
  }

  /// 桌面端调起系统文件管理器定位离线目录
  static Future<void> revealFolder(BuildContext context, String taskDirPath) async {
    final dir = Directory(taskDirPath);
    if (!dir.existsSync()) {
      _toast(context, '本地缓存目录尚不存在');
      return;
    }
    try {
      if (Platform.isWindows) {
        await Process.start('explorer.exe', [dir.path]);
      } else if (Platform.isMacOS) {
        await Process.start('open', [dir.path]);
      } else if (Platform.isLinux) {
        await Process.start('xdg-open', [dir.path]);
      } else {
        _toast(context, '目录路径: ${dir.path}');
      }
    } catch (e) {
      if (context.mounted) _toast(context, '打开目录失败: $e');
    }
  }
}
