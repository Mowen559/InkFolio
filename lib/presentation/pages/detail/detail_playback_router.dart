import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../core/engine/episode_cluster.dart';
import '../../../core/engine/hiker_isolate_runner.dart';
import '../../../core/engine/hiker_ui_actions.dart';
import '../../../core/player/audio_service.dart';
import '../../../core/player/models/audio_metadata_cleaner.dart';
import '../../../core/router/hiker_action.dart';
import '../../../core/router/hiker_action_parser.dart';
import '../../../core/router/hiker_media_router.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/hiker_rich_text.dart';
import '../comic_reader_page.dart';
import '../novel_reader_page.dart';
import '../txt_reader_page.dart';

/// 影视详情页多模态媒体播放与阅读导航分流路由器
///
/// 专职负责视频、音频、TXT、小说、漫画多模态路由导航与防重入压栈守卫。
class DetailPlaybackRouter {
  final BuildContext Function() contextProvider;
  final HikerRule rule;
  final RuleItem rootItem;
  final String cleanTargetUrl;
  final List<RuleItem> Function() detailItemsProvider;
  final List<Map<String, String>> Function() episodesProvider;
  final List<ClusteredEpisode> Function() clusteredEpisodesProvider;
  final HikerIsolateRunner? Function() jsEngineProvider;
  final bool Function() isAudioProvider;
  final bool Function() isNovelProvider;
  final bool Function() isComicProvider;
  final void Function(VoidCallback fn) setState;
  final VoidCallback onRefreshDetail;
  final void Function(List<RuleItem> items) onUpdateDetailItems;

  bool isOpeningMedia = false;
  int? openingEpisodeIndex;

  DetailPlaybackRouter({
    required this.contextProvider,
    required this.rule,
    required this.rootItem,
    required this.cleanTargetUrl,
    required this.detailItemsProvider,
    required this.episodesProvider,
    required this.clusteredEpisodesProvider,
    required this.jsEngineProvider,
    required this.isAudioProvider,
    required this.isNovelProvider,
    required this.isComicProvider,
    required this.setState,
    required this.onRefreshDetail,
    required this.onUpdateDetailItems,
  });

  BuildContext get context => contextProvider();
  List<RuleItem> get _detailItems => detailItemsProvider();
  List<Map<String, String>> get _episodes => episodesProvider();
  List<ClusteredEpisode> get _clusteredEpisodes => clusteredEpisodesProvider();

  void playDetectedMedia(String url, String title) {
    HikerMediaRouter.openDetected(
      context,
      url,
      title: title,
      rule: rule,
      detailUrl: cleanTargetUrl,
      onVideo: (playUrl, playTitle) =>
          navigateToMedia(url: playUrl, title: playTitle, resolvedVideo: true),
    );
  }

  void navigateToMedia({
    required String url,
    required String title,
    int index = 0,
    bool resolvedVideo = false,
  }) {
    if (isOpeningMedia) return;
    isOpeningMedia = true;

    final resolvedIndex = _resolveEpisodeIndex(url, title, index);
    openingEpisodeIndex = resolvedIndex;
    setState(() {});

    _scheduleLockTimeout();

    final isAudio = isAudioProvider();
    final isNovel = isNovelProvider();
    final isComic = isComicProvider();

    final navigation = resolvedVideo
        ? HikerNavigation(kind: HikerNavKind.video, url: url)
        : HikerActionParser.parseNavigation(url, preferAudio: isAudio);
    final isEpisode = _episodes.any(
        (episode) => episode['url'] == url || episode['primaryUrl'] == url);
    final isDeferred = const {'lazyRule', 'lazy', 'webLazyRule'}
        .contains(HikerActionParser.parseScriptAction(url)?.marker);
    final playAsAudio = navigation.kind == HikerNavKind.audio ||
        (isAudio && isEpisode && navigation.kind == HikerNavKind.unknown);
    final isVideoEpisode = isEpisode &&
        !isAudio &&
        !isNovel &&
        !isComic &&
        (navigation.kind == HikerNavKind.browser || isDeferred);
    final isNovelItem = navigation.kind == HikerNavKind.novel ||
        (navigation.kind == HikerNavKind.unknown && isNovel && !playAsAudio);
    final isComicItem = navigation.kind == HikerNavKind.comic ||
        navigation.kind == HikerNavKind.pics ||
        (navigation.kind == HikerNavKind.unknown && isComic && !playAsAudio);

    // 0. 指令与交互协议分流
    if (!playAsAudio &&
        !isVideoEpisode &&
        !isNovelItem &&
        !isComicItem &&
        navigation.kind != HikerNavKind.video &&
        (isDeferred ||
            url.startsWith('toast://') ||
            url.startsWith('copy://') ||
            url.startsWith('share://') ||
            url.startsWith('input://') ||
            url.startsWith('select://') ||
            url.startsWith('confirm://') ||
            (url.startsWith('hiker://') && !url.startsWith('hiker://video')))) {
      _unlock();
      _dispatchProtocolAction(url, title, index);
      return;
    }

    // 1. Txt 文本阅读器
    if (navigation.kind == HikerNavKind.txt) {
      _unlock();
      final path = navigation.url;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => TxtReaderPage(
            title: rootItem.title,
            url: path.startsWith('http') ? path : null,
            filePath: !path.startsWith('http') ? path : null,
            initialText: rootItem.desc,
          ),
        ),
      );
      return;
    }

    // 2. 小说阅读器
    if (isNovelItem) {
      _unlock();
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => NovelReaderPage(
            bookTitle: rootItem.title,
            chapterTitle: (isEpisode && resolvedIndex < _episodes.length)
                ? (_episodes[resolvedIndex]['title'] ?? title)
                : title,
            initialContent: rootItem.desc ?? '正在载入正文...',
            chapters: _readerChapters(url, title, isEpisode),
            initialChapterIndex: isEpisode ? resolvedIndex : 0,
            rule: rule,
            detailUrl: cleanTargetUrl,
          ),
        ),
      );
      return;
    }

    // 3. 漫画阅读器
    if (isComicItem) {
      _unlock();
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ComicReaderPage(
            comicTitle: rootItem.title,
            episodeTitle: (isEpisode && resolvedIndex < _episodes.length)
                ? (_episodes[resolvedIndex]['title'] ?? title)
                : title,
            images: navigation.picUrls ?? const [],
            episodes: _readerChapters(url, title, isEpisode),
            initialEpisodeIndex: isEpisode ? resolvedIndex : 0,
            rule: rule,
            detailUrl: cleanTargetUrl,
          ),
        ),
      );
      return;
    }

    // 4. 音频流
    if (playAsAudio) {
      _unlock();
      final playlist = [
        for (var i = 0; i < _episodes.length; i++)
          _audioTrack(
            _episodes[i]['url'] ?? '',
            _episodes[i]['title'] ?? '',
            episodeIndex: i,
          ),
      ];
      final track = isEpisode ? playlist[resolvedIndex] : _audioTrack(url, title);
      HikerMediaRouter.openAudio(context, track, playlist: playlist);
      return;
    }

    // 5. 视频播放器 (默认流媒体通道)
    Navigator.of(context).pushNamed(
      '/player',
      arguments: {
        'videoUrl': navigation.kind == HikerNavKind.video ? navigation.url : url,
        'title': title,
        'ruleTitle': rule.title,
        'detailUrl': cleanTargetUrl,
        'episodes': _episodes,
        'initialEpisodeIndex': resolvedIndex,
      },
    ).then((_) {
      _unlock();
    });
  }

  int _resolveEpisodeIndex(String url, String title, int defaultIndex) {
    if (defaultIndex == 0 && _episodes.isNotEmpty) {
      final byUrl = _episodes.indexWhere((ep) => ep['url'] == url || ep['primaryUrl'] == url);
      if (byUrl >= 0) return byUrl;
      final cleanTargetTitle = HikerRichText.getPlainText(title).trim();
      final byTitle = _episodes.indexWhere(
        (ep) => HikerRichText.getPlainText(ep['title'] ?? '').trim() == cleanTargetTitle,
      );
      if (byTitle >= 0) return byTitle;
    }
    return defaultIndex;
  }

  void _scheduleLockTimeout() {
    Future.delayed(const Duration(seconds: 4), () {
      if (isOpeningMedia) {
        _unlock();
      }
    });
  }

  void _unlock() {
    setState(() {
      isOpeningMedia = false;
      openingEpisodeIndex = null;
    });
  }

  void _dispatchProtocolAction(String url, String title, int index) {
    HikerActionDispatcher.dispatchClick(
      context: context,
      item: RuleItem(title: title, url: url),
      rule: rule,
      onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v),
      onRefresh: onRefreshDetail,
      onBack: (refresh) {
        if (refresh) {
          onRefreshDetail();
        } else if (context.mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      },
      onUpdateItems: onUpdateDetailItems,
      onUiAction: (action) {
        final current = _detailItems;
        final updated = HikerUiActions.applyActions(current, [action]);
        onUpdateDetailItems(updated);
      },
      onPlayVideo: (playUrl, playTitle) =>
          navigateToMedia(url: playUrl, title: playTitle, index: index, resolvedVideo: true),
      currentUrl: cleanTargetUrl,
    );
  }

  List<Map<String, dynamic>> _readerChapters(String url, String title, bool isEpisode) {
    if (!isEpisode) {
      final item = _detailItems.where((item) => item.url == url).firstOrNull;
      return [
        {'url': url, 'title': title, 'extra': item?.extra ?? rootItem.extra},
      ];
    }
    return [
      for (var i = 0; i < _episodes.length; i++)
        {
          ..._episodes[i],
          if (i < _clusteredEpisodes.length)
            'extra': _clusteredEpisodes[i].primaryItem.extra,
        },
    ];
  }

  AudioTrack _audioTrack(String url, String title, {int? episodeIndex}) {
    final item = episodeIndex != null && episodeIndex < _clusteredEpisodes.length
        ? _clusteredEpisodes[episodeIndex].primaryItem
        : null;
    return AudioTrack(
      id: url,
      title: AudioMetadataCleaner.cleanTitle(title, fallbackTitle: rootItem.title),
      artist: AudioMetadataCleaner.cleanArtist(rootItem.title, fallbackArtist: rule.title),
      url: url,
      coverUrl: rootItem.img,
      ruleTitle: rule.title,
      rule: rule,
      detailUrl: cleanTargetUrl,
      pageParams: HikerActionDispatcher.extractPageParams(
        item,
        cleanTargetUrl,
        jsEngineProvider()?.pageParams,
      ),
    );
  }
}
