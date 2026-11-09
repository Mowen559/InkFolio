import 'package:flutter/material.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/rule.dart';
import '../browser/hiker_browser_service.dart';
import '../player/audio_service.dart';
import '../../presentation/pages/novel_reader_page.dart';
import '../../presentation/pages/comic_reader_page.dart';
import '../../presentation/pages/audio_stage_page.dart';

/// 海阔视界自定义协议与用户点击分发中枢
class HikerActionDispatcher {
  /// 处理条目点击总入口
  static Future<void> dispatchClick({
    required BuildContext context,
    required RuleItem item,
    required HikerRule rule,
    required Function(String key, String value) onVarChanged,
    required VoidCallback onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
  }) async {
    final rawUrl = (item.url ?? '').trim();
    if (rawUrl.isEmpty || rawUrl == 'hiker://empty') return;

    // 1. Toast 协议
    if (rawUrl.startsWith('toast://')) {
      final msg = Uri.decodeComponent(rawUrl.replaceFirst('toast://', ''));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
      );
      return;
    }

    // 2. Select 选择器协议 (select://标题?选项1,选项2@lazyRule=...)
    if (rawUrl.startsWith('select://')) {
      await _handleSelectProtocol(
        context: context,
        url: rawUrl,
        item: item,
        rule: rule,
        onRefresh: onRefresh,
      );
      return;
    }

    // 3. 小说阅读协议 (read:// 或 hiker://read)
    if (rawUrl.startsWith('read://') || rawUrl.startsWith('hiker://read')) {
      final cleanUrl = rawUrl.replaceFirst('read://', '').replaceFirst('hiker://read?', '').replaceFirst('hiker://read', '');
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => NovelReaderPage(
            bookTitle: item.title,
            chapterTitle: '正文阅读',
            initialContent: item.desc ?? '正在载入内容...',
            rule: rule,
            detailUrl: cleanUrl,
          ),
        ),
      );
      return;
    }

    // 4. 漫画阅读协议 (comic:// 或 hiker://comic)
    if (rawUrl.startsWith('comic://') || rawUrl.startsWith('hiker://comic')) {
      final cleanUrl = rawUrl.replaceFirst('comic://', '').replaceFirst('hiker://comic?', '').replaceFirst('hiker://comic', '');
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ComicReaderPage(
            comicTitle: item.title,
            episodeTitle: '图集阅览',
            images: item.img != null ? [item.img!] : [],
            rule: rule,
            detailUrl: cleanUrl,
          ),
        ),
      );
      return;
    }

    // 5. 音频直链与有声书协议 (.mp3, .m4a, .flac, 或 hiker://audio)
    if (_isAudioStream(rawUrl)) {
      AudioService.instance.playTrack(
        AudioTrack(
          id: rawUrl,
          title: item.title,
          artist: rule.title,
          url: rawUrl,
          coverUrl: item.img,
          ruleTitle: rule.title,
        ),
      );
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => const AudioStagePage(),
          fullscreenDialog: true,
        ),
      );
      return;
    }

    // 6. 原生视频流直链判定 (.m3u8, .mp4, .flv, 或明确标注 isVideo)
    if (_isPlayableStream(rawUrl)) {
      onPlayVideo(rawUrl, item.title);
      return;
    }

    // 4. 网页浏览模式 (hiker://web, web://, 或明确标注 #isWeb=true#)
    if (rawUrl.startsWith('hiker://web') ||
        rawUrl.startsWith('web://') ||
        rawUrl.contains('#isWeb=true#')) {
      final cleanUrl = rawUrl
          .replaceFirst('hiker://web?', '')
          .replaceFirst('hiker://web', '')
          .replaceFirst('web://', '')
          .replaceAll('#isWeb=true#', '')
          .trim();
      HikerBrowserService.instance.openInAppBrowser(
        context,
        url: cleanUrl,
        title: item.title,
        onMediaDetected: (stream) => onPlayVideo(stream, item.title),
      );
      return;
    }

    // 5. 普通网页或二级详情页 (导航进入详情页)
    Navigator.of(context).pushNamed(
      '/detail',
      arguments: {
        'rule': rule,
        'item': item,
        'targetUrl': rawUrl,
      },
    );
  }

  /// 判定是否为直接播放的音视频直链
  static bool _isAudioStream(String url) {
    final lower = url.toLowerCase().split('?')[0];
    return lower.endsWith('.mp3') ||
        lower.endsWith('.m4a') ||
        lower.endsWith('.flac') ||
        lower.endsWith('.aac') ||
        url.startsWith('hiker://audio');
  }

  static bool _isPlayableStream(String url) {
    final lower = url.toLowerCase().split('?')[0];
    return lower.endsWith('.m3u8') ||
        lower.endsWith('.mp4') ||
        lower.endsWith('.flv') ||
        url.contains('#isVideo=true#') ||
        url.startsWith('hiker://video');
  }

  /// 解析并弹出原生 BottomSheet 选择框
  static Future<void> _handleSelectProtocol({
    required BuildContext context,
    required String url,
    required RuleItem item,
    required HikerRule rule,
    required VoidCallback onRefresh,
  }) async {
    try {
      final uriParts = url.split('@lazyRule=')[0].replaceFirst('select://', '');
      final queryIndex = uriParts.indexOf('?');
      String title = '请选择';
      List<String> options = [];

      if (queryIndex != -1) {
        title = Uri.decodeComponent(uriParts.substring(0, queryIndex));
        final optionsStr = uriParts.substring(queryIndex + 1);
        options = optionsStr.split(',').where((s) => s.isNotEmpty).toList();
      }

      if (options.isEmpty) return;

      final selected = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (ctx) {
          return SafeArea(
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 16),
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.7,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.of(ctx).pop(),
                        ),
                      ],
                    ),
                  ),
                  const Divider(),
                  Expanded(
                    child: ListView.builder(
                      itemCount: options.length,
                      itemBuilder: (ctx, index) {
                        final opt = options[index];
                        return ListTile(
                          title: Text(opt),
                          onTap: () => Navigator.of(ctx).pop(opt),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );

      if (selected != null) {
        // 用户选定后触发换源并刷新界面
        onRefresh();
      }
    } catch (_) {}
  }
}
