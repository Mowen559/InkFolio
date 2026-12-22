import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../core/database/app_database.dart';
import '../../../core/engine/audio_queue_cluster.dart';
import '../../../core/player/audio_service.dart';
import '../../../core/player/models/audio_metadata_cleaner.dart';
import '../../../core/player/player_launch_guard.dart';
import '../../../core/router/hiker_action_parser.dart';
import '../../../core/router/hiker_media_router.dart';
import '../../../domain/models/rule.dart';
import '../../pages/comic_reader_page.dart';
import '../../pages/subpage_page.dart';

/// X5 WebView `fy_bridge_app.open` / `showPic` / `playVideos` 原生路由与分流辅助器
class EmbeddedWebviewActionsHelper {
  EmbeddedWebviewActionsHelper._();

  static final RegExp _audioExtRegex = RegExp(
    r'\.(?:mp3|flac|wav|aac|m4a|ogg|opus|wma)(?:$|[?#;])',
    caseSensitive: false,
  );
  static final RegExp _videoExtRegex = RegExp(
    r'\.(?:mp4|m3u8|mkv|flv|ts|mov|webm|avi)(?:$|[?#;])',
    caseSensitive: false,
  );

  static Future<HikerRule?> _lookupRuleSafe(String title) async {
    final clean = title.trim();
    if (clean.isEmpty) return null;
    final memHit = AppDatabase.getCachedRuleByTitle(clean);
    if (memHit != null) return memHit;
    if (!AppDatabase.instance.isDatabaseOpen) return null;
    try {
      return await AppDatabase.instance.getRuleByTitle(clean);
    } catch (_) {
      return null;
    }
  }

  /// 处理 X5 页面通过 `fy_bridge_app.open(json)` 触发的子页面或详情跳转
  static Future<void> handleBridgeOpenSubpage(
    BuildContext context,
    String rawJson, {
    String? fallbackRuleTitle,
    bool isMounted = true,
  }) async {
    if (!isMounted || !context.mounted) return;
    try {
      final trimmed = rawJson.trim();
      final dynamic decoded = trimmed.startsWith('{')
          ? jsonDecode(trimmed)
          : <String, dynamic>{'url': trimmed};
      if (decoded is! Map) return;
      final ruleName = '${decoded['rule'] ?? fallbackRuleTitle ?? ''}'.trim();
      final title = '${decoded['title'] ?? ''}'.trim();
      final url = '${decoded['url'] ?? ''}'.trim();
      final findRule = '${decoded['findRule'] ?? decoded['find_rule'] ?? ''}'.trim();
      final preRule = '${decoded['preRule'] ?? ''}'.trim();
      final colType = '${decoded['col_type'] ?? ''}'.trim();
      final group = '${decoded['group'] ?? ''}'.trim();
      final extra = decoded['extra'];
      debugPrint('[HikerEmbeddedWebview] fba.open: rule=$ruleName title=$title url=$url col=$colType findLen=${findRule.length}');

      final existing = await _lookupRuleSafe(ruleName);
      if (!context.mounted) return;

      final baseRule = existing ??
          HikerRule(
            id: 'x5_open_${ruleName.hashCode}',
            title: ruleName.isNotEmpty ? ruleName : (title.isNotEmpty ? title : '子页面'),
            url: url.isNotEmpty ? url : 'hiker://empty',
            colType: colType.isNotEmpty ? colType : 'x5_webview_single',
            findRule: findRule.isNotEmpty ? findRule : null,
            preRule: preRule.isNotEmpty ? preRule : null,
            group: group.isNotEmpty ? group : null,
          );

      final pathMatch = RegExp(r'^hiker://page/([^?#]+)').firstMatch(url);
      final subPath = pathMatch?.group(1)?.trim() ?? 'x5_open';
      var effectiveInlineRule = findRule;
      final hasInlineSource = (url.isNotEmpty && url != 'hiker://empty') ||
          (extra is Map &&
              ((extra['html']?.toString().trim().isNotEmpty ?? false) ||
                  (extra['js']?.toString().trim().isNotEmpty ?? false)));
      if (effectiveInlineRule.isEmpty && pathMatch == null && hasInlineSource) {
        effectiveInlineRule =
            'js: setResult([{ title: ${jsonEncode(title)}, url: ${jsonEncode(url)}, col_type: ${jsonEncode(colType.isNotEmpty ? colType : 'x5_webview_single')}, desc: ${jsonEncode(decoded['desc'] ?? '100%')}, extra: ${jsonEncode(extra is Map ? extra : const <String, dynamic>{})} }]);';
      }

      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SubpagePage(
            rule: baseRule,
            subpagePath: subPath,
            initialTitle: title.isNotEmpty ? title : baseRule.title,
            targetUrl: url.isNotEmpty ? url : null,
            inlineRule: effectiveInlineRule.isNotEmpty ? effectiveInlineRule : null,
          ),
        ),
      );
    } catch (e) {
      debugPrint('[HikerEmbeddedWebview] openSubpage parse error: $e');
    }
  }

  /// 处理 X5 页面通过 `fy_bridge_app.showPic(url)` 触发的图集/漫画阅读
  static Future<void> handleBridgeShowPic(
    BuildContext context,
    String rawUrl, {
    String? ruleTitle,
    bool isMounted = true,
  }) async {
    if (!isMounted || !context.mounted) return;
    final clean = rawUrl.trim();
    if (clean.isEmpty) return;

    final picList = clean.startsWith('pics://')
        ? clean
            .substring('pics://'.length)
            .split('&&')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList()
        : <String>[clean];
    if (picList.isEmpty) return;

    final rule = await _lookupRuleSafe(ruleTitle ?? '');
    if (!context.mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ComicReaderPage(
          comicTitle: ruleTitle?.trim().isNotEmpty == true ? ruleTitle!.trim() : '图集阅读',
          episodeTitle: '第 1 话',
          images: picList,
          rule: rule,
          detailUrl: clean,
        ),
      ),
    );
  }

  /// 区分视频选集与音频播放列表，分别路由至 `PlayerPage` 与 `AudioStagePage`
  static void handleBridgePlayVideos(
    BuildContext context,
    String rawJson, {
    String? ruleTitle,
    bool isMounted = true,
    void Function(String)? onPlayVideos,
  }) {
    if (onPlayVideos != null) {
      onPlayVideos(rawJson);
      return;
    }
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! List || decoded.isEmpty) return;
      final maps = decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      if (maps.isEmpty) return;

      final isAudio = _looksLikeAudioList(maps, ruleTitle: ruleTitle);
      if (isAudio) {
        _openAudioPlaylist(context, maps, ruleTitle: ruleTitle, isMounted: isMounted);
      } else {
        _openVideoPlaylist(context, maps, ruleTitle: ruleTitle, isMounted: isMounted);
      }
    } catch (e) {
      debugPrint('[HikerEmbeddedWebview] playVideos parse error: $e');
    }
  }

  @visibleForTesting
  static bool isAudioPlaylistForTesting(List<Map<String, dynamic>> rows, {String? ruleTitle}) =>
      _looksLikeAudioList(rows, ruleTitle: ruleTitle);

  static bool _looksLikeAudioList(List<Map<String, dynamic>> rows, {String? ruleTitle}) {
    var hasVideoHint = false;
    var hasAudioHint = false;
    for (final item in rows) {
      if (item['isMusic'] == true) hasAudioHint = true;
      final rawUrl = '${item['url'] ?? ''}'.trim();
      final lower = rawUrl.toLowerCase();
      if (lower.contains('ismusic=true') || _audioExtRegex.hasMatch(lower)) {
        hasAudioHint = true;
      }
      if (lower.contains('isvideo=true') ||
          _videoExtRegex.hasMatch(lower) ||
          (rawUrl.startsWith('{') && rawUrl.contains('"urls"'))) {
        hasVideoHint = true;
      }
    }
    if (hasVideoHint) return false;
    if (hasAudioHint) return true;
    final cleanTitle = ruleTitle?.trim() ?? '';
    return cleanTitle.isNotEmpty &&
        HikerMediaRouter.prefersAudio(HikerRule(id: '', title: cleanTitle, url: ''));
  }

  static void _openVideoPlaylist(
    BuildContext context,
    List<Map<String, dynamic>> rows, {
    String? ruleTitle,
    required bool isMounted,
  }) {
    if (!isMounted || !context.mounted) return;
    final episodes = <Map<String, String>>[];
    var selectedIdx = 0;
    for (final item in rows) {
      final epUrl = '${item['url'] ?? ''}'.trim();
      if (epUrl.isEmpty) continue;
      final epTitle = '${item['title'] ?? '第${episodes.length + 1}集'}'.trim();
      final origUrl = '${item['originalUrl'] ?? ''}'.trim();
      if (item['use'] == true) selectedIdx = episodes.length;
      episodes.add({
        'title': epTitle.isNotEmpty ? epTitle : '第${episodes.length + 1}集',
        'url': epUrl,
        if (origUrl.isNotEmpty) 'originalUrl': origUrl,
      });
    }
    if (episodes.isEmpty) return;

    final currentEp = episodes[selectedIdx];
    final currentUrl = currentEp['url'] ?? '';
    final cleanTitle = ruleTitle?.trim();
    debugPrint('[HikerEmbeddedWebview] 路由至视频播放器: ${episodes.length} 集, 当前索引=$selectedIdx');
    PlayerLaunchGuard.pushNamedVideoPlayer(
      context,
      arguments: {
        'videoUrl': currentUrl,
        if ((currentEp['originalUrl'] ?? '').isNotEmpty) 'sourceUrl': currentEp['originalUrl'],
        'title': currentEp['title'] ?? (cleanTitle ?? '视频播放'),
        if (cleanTitle != null && cleanTitle.isNotEmpty) 'seriesTitle': cleanTitle,
        if (cleanTitle != null && cleanTitle.isNotEmpty) 'ruleTitle': cleanTitle,
        'episodes': episodes,
        'initialEpisodeIndex': selectedIdx,
      },
    );
  }

  static void _openAudioPlaylist(
    BuildContext context,
    List<Map<String, dynamic>> rows, {
    String? ruleTitle,
    required bool isMounted,
  }) {
    AudioTrack? currentTrack;
    final playlist = <AudioTrack>[];
    for (final item in rows) {
      final rawTitle = item['title']?.toString() ?? '未知音频';
      final rawUrl = item['url']?.toString() ?? '';
      final cleanUrl = HikerActionParser.extractUrlAndHeaders(rawUrl).url.trim();
      if (cleanUrl.isEmpty) continue;
      final rawArtist = item['artist']?.toString() ?? item['author']?.toString();
      final splitMeta = AudioQueueCluster.splitTitleAndArtist(
        rawTitle,
        desc: rawArtist,
        fallbackRuleTitle: ruleTitle,
        defaultArtist: AudioMetadataCleaner.cleanArtist(ruleTitle, fallbackArtist: '音频'),
      );
      final cover = (item['pic'] ?? item['pic_url'] ?? item['img'] ?? item['cover'])?.toString();
      final lyric = (item['lyric'] ?? item['lrc'])?.toString();
      final track = AudioTrack(
        id: rawUrl,
        title: splitMeta.title,
        artist: splitMeta.artist,
        url: rawUrl,
        coverUrl: (cover != null && cover.trim().isNotEmpty) ? cover.trim() : null,
        lyric: (lyric != null && lyric.trim().isNotEmpty) ? lyric : null,
        ruleTitle: ruleTitle,
        sourceUrl: rawUrl,
      );
      playlist.add(track);
      if (item['use'] == true) currentTrack = track;
    }
    currentTrack ??= playlist.isNotEmpty ? playlist.first : null;
    if (currentTrack != null && isMounted && context.mounted) {
      HikerMediaRouter.openAudio(context, currentTrack, playlist: playlist);
    }
  }
}
