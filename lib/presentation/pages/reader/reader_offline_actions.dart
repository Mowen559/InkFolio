import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../../core/audio/audio_service.dart';
import '../../../core/download/download_service.dart';
import '../../../domain/models/rule.dart';
import '../downloads_page.dart';

/// 音频、小说与漫画/图集页面的统一离线缓存触发器与本地图像兼容渲染辅助
class ReaderOfflineActions {
  ReaderOfflineActions._();

  static void _showQueuedSnackBar(BuildContext context, String label) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(label),
        action: SnackBarAction(
          label: '查看管理',
          onPressed: () {
            if (context.mounted) {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const DownloadsPage()),
              );
            }
          },
        ),
      ),
    );
  }

  /// 缓存当前音乐或听书章节
  static Future<void> cacheAudioTrack(BuildContext context, AudioTrack track) async {
    final mediaType = track.isAudiobook
        ? DownloadMediaType.audiobook.key
        : DownloadMediaType.music.key;
    final cleanSeries = track.album?.trim().isNotEmpty == true
        ? track.album!.trim()
        : (track.isAudiobook ? track.ruleTitle ?? '有声听书' : track.artist);
    final rawId = '${track.ruleTitle ?? 'audio'}_${cleanSeries}_${track.title}';
    final id = rawId.replaceAll(RegExp(r'[\\/:*?"<>|\s]'), '_');
    await DownloadService.instance.enqueueTask(
      id: id,
      ruleTitle: track.ruleTitle ?? (track.isAudiobook ? '听书' : '音乐'),
      seriesTitle: cleanSeries,
      episodeTitle: track.title,
      videoUrl: track.url,
      mediaType: mediaType,
      detailUrl: track.detailUrl,
    );
    if (context.mounted) {
      _showQueuedSnackBar(context, '已加入离线缓存: ${track.title}');
    }
  }

  /// 弹窗选择并离线缓存小说（后续 50 章 / 全本）
  static Future<void> cacheNovelChapters(
    BuildContext context, {
    required String bookTitle,
    required List<Map<String, dynamic>> chapters,
    required int currentIndex,
    required String currentChapterTitle,
    required String currentContent,
    HikerRule? rule,
    String? detailUrl,
  }) async {
    final effectiveChapters = chapters.isNotEmpty
        ? chapters
        : [
            {'title': currentChapterTitle, 'url': '', 'content': currentContent}
          ];
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.menu_book_rounded),
              title: Text('缓存全本 (${effectiveChapters.length} 章)'),
              subtitle: const Text('合并保存为离线小说，可在“离线缓存 -> 小说”直接阅读与清理'),
              onTap: () => Navigator.pop(ctx, 'all'),
            ),
            if (effectiveChapters.length - currentIndex > 50)
              ListTile(
                leading: const Icon(Icons.bolt_rounded),
                title: const Text('缓存后续 50 章'),
                subtitle: Text('从第 ${currentIndex + 1} 章起缓存'),
                onTap: () => Navigator.pop(ctx, 'next50'),
              ),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted) return;

    final start = choice == 'next50' ? currentIndex : 0;
    final maxCount = choice == 'next50' ? 50 : null;
    final label = choice == 'next50' ? '后续50章' : '全本 (${effectiveChapters.length}章)';
    final id = 'novel_${rule?.title ?? 'book'}_${bookTitle}_$choice'
        .replaceAll(RegExp(r'[\\/:*?"<>|\s]'), '_');

    await DownloadService.instance.enqueueNovelChapters(
      id: id,
      ruleTitle: rule?.title ?? '小说',
      bookTitle: bookTitle,
      label: label,
      chapters: effectiveChapters,
      rule: rule,
      detailUrl: detailUrl,
      startIndex: start,
      maxCount: maxCount,
    );
    if (context.mounted) {
      _showQueuedSnackBar(context, '已开始离线缓存小说: $bookTitle ($label)');
    }
  }

  /// 离线缓存当前漫画/图集页面图片组
  static Future<void> cacheComicAlbum(
    BuildContext context, {
    required String comicTitle,
    required String episodeTitle,
    required List<String> images,
    HikerRule? rule,
  }) async {
    if (images.isEmpty) return;
    final id = 'img_${rule?.title ?? 'comic'}_${comicTitle}_$episodeTitle'
        .replaceAll(RegExp(r'[\\/:*?"<>|\s]'), '_');
    await DownloadService.instance.enqueueImageAlbum(
      id: id,
      ruleTitle: rule?.title ?? '图片',
      albumTitle: comicTitle,
      chapterTitle: '$episodeTitle (${images.length}P)',
      imageUrls: images,
    );
    if (context.mounted) {
      _showQueuedSnackBar(context, '已加入离线图片缓存: $episodeTitle (${images.length} 张)');
    }
  }

  /// 兼容本地已下载文件与远端 URL 的漫画/图集渲染器
  static Widget buildComicImage(String imgUrl, {required BoxFit fit}) {
    final trimmed = imgUrl.trim();
    if (trimmed.startsWith('file://') ||
        trimmed.startsWith('/') ||
        RegExp(r'^[a-zA-Z]:[/\\]').hasMatch(trimmed)) {
      var localPath = trimmed;
      if (localPath.startsWith('file://')) {
        try {
          localPath = Uri.parse(localPath).toFilePath(windows: Platform.isWindows);
        } catch (_) {
          localPath = localPath.replaceFirst(RegExp(r'^file://+'), '');
        }
      }
      return Image.file(
        File(localPath),
        fit: fit,
        errorBuilder: (_, __, ___) => _errorBox(fit),
      );
    }
    return CachedNetworkImage(
      imageUrl: trimmed,
      fit: fit,
      placeholder: (_, __) => Container(
        height: fit == BoxFit.fitWidth ? 300 : null,
        color: fit == BoxFit.fitWidth ? Colors.grey.shade900 : null,
        child: const Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white24),
          ),
        ),
      ),
      errorWidget: (_, __, ___) => _errorBox(fit),
    );
  }

  static Widget _errorBox(BoxFit fit) => Container(
        height: fit == BoxFit.fitWidth ? 200 : null,
        color: fit == BoxFit.fitWidth ? Colors.grey.shade900 : null,
        alignment: Alignment.center,
        child: const Text('图片加载失败', style: TextStyle(color: Colors.white38)),
      );
}
