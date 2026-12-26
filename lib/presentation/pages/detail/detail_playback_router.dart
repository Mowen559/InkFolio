import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/database/app_database.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/engine/audio_queue_cluster.dart';
import '../../../core/engine/episode_cluster.dart';
import '../../../core/engine/hiker_isolate_runner.dart';
import '../../../core/engine/hiker_ui_actions.dart';
import '../../../core/history/history_episode_snapshot.dart';
import '../../../core/player/audio_service.dart';
import '../../../core/player/models/audio_metadata_cleaner.dart';
import '../../../core/player/player_launch_guard.dart';
import '../../../core/player/video_pip_manager.dart';
import '../../../core/router/action/comic_context_helper.dart';
import '../../../core/router/hiker_action.dart';
import '../../../core/router/hiker_action_parser.dart';
import '../../../core/router/hiker_media_router.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/hiker_item_context_menu.dart';
import '../../components/hiker_rich_text.dart';
import '../comic_reader_page.dart';
import '../novel_reader_page.dart';
import '../player/inline_player_bridge.dart';
import '../txt_reader_page.dart';

/// 影视详情页多模态媒体播放、阅读导航分流与长按上下文菜单路由器
class DetailPlaybackRouter {
  final BuildContext Function() contextProvider;
  final bool Function() isMounted;
  final HikerRule rule;
  final RuleItem rootItem;
  final String rawTargetUrl;
  final String cleanTargetUrl;
  final String? effectiveInlineRule;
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
  final void Function(List<HikerUiAction> actions)? onUiActions;
  final void Function(InlinePlaybackRequest request)? onInlinePlayVideo;
  final bool Function()? canHostInlineProvider;
  final VoidCallback? onMediaReturned;

  bool isOpeningMedia = false;
  int? openingEpisodeIndex;

  DetailPlaybackRouter({
    required this.contextProvider,
    required this.isMounted,
    required this.rule,
    required this.rootItem,
    required this.rawTargetUrl,
    required this.cleanTargetUrl,
    this.effectiveInlineRule,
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
    this.onUiActions,
    this.onInlinePlayVideo,
    this.canHostInlineProvider,
    this.onMediaReturned,
  });

  BuildContext get context => contextProvider();
  List<RuleItem> get _detailItems => detailItemsProvider();
  List<Map<String, String>> get _episodes => episodesProvider();
  List<ClusteredEpisode> get _clusteredEpisodes => clusteredEpisodesProvider();
  String? get _resolvedCoverUrl => HistoryEpisodeSnapshot.resolveDetailCoverUrl(rootItem, _detailItems);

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

  void showDetailItemMenu(RuleItem item) {
    HikerItemContextMenu.show(
      context: context,
      item: item,
      rule: rule,
      onExecuteAction: (synthetic) => dispatchItemClick(synthetic),
    );
  }

  int _lockGeneration = 0;

  void dispatchItemClick(RuleItem item) {
    if (isOpeningMedia) return;
    isOpeningMedia = true;
    final gen = ++_lockGeneration;
    if (isMounted()) setState(() {});
    _scheduleLockTimeout(gen);

    var routedToPlayer = false;
    final dedupeKey = 'detail:${item.title}:${item.url ?? ''}';
    final cleanSeries = HikerRichText.getPlainText(rootItem.title).replaceFirst(RegExp(r'^剧名[:：]\s*'), '').trim();
    final dispatchItem = item.copyWith(
      img: (item.img != null && item.img!.trim().isNotEmpty) ? item.img : _resolvedCoverUrl,
      extra: ComicContextHelper.buildClickExtra(item: item, seriesTitle: cleanSeries, detailUrl: cleanTargetUrl, frameItems: _detailItems),
    );
    PlayerLaunchGuard.runGuardedAction(
      () async {
        final tapGen = PlayerLaunchGuard.currentGeneration;
        await HikerActionDispatcher.dispatchClick(
          context: context,
          item: dispatchItem,
          rule: rule,
          onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v),
          onRefresh: onRefreshDetail,
          onUpdateItems: onUpdateDetailItems,
          onUiAction: (action) {
            if (onUiActions != null) {
              onUiActions!([action]);
            } else {
              onUpdateDetailItems(HikerUiActions.applyActions(_detailItems, [action]));
            }
          },
          onPlayVideo: (url, title) {
            if (!PlayerLaunchGuard.isCurrentGeneration(tapGen) || gen != _lockGeneration) return;
            routedToPlayer = true;
            navigateToMedia(url: url, title: title, resolvedVideo: true);
          },
          currentUrl: cleanTargetUrl,
          currentItems: _detailItems,
        );
      },
      dedupeKey: dedupeKey,
    ).whenComplete(() {
      if (!routedToPlayer && PlayerLaunchGuard.activeVideoRouteCount == 0 && isOpeningMedia && gen == _lockGeneration) {
        _unlock();
      }
    });
  }

  void navigateToMedia({
    required String url,
    required String title,
    int index = 0,
    bool resolvedVideo = false,
    Duration? initialPosition,
  }) {
    if (isOpeningMedia && !resolvedVideo) return;
    isOpeningMedia = true;
    final gen = resolvedVideo ? _lockGeneration : ++_lockGeneration;

    final resolvedIndex = _resolveEpisodeIndex(url, title, index);
    openingEpisodeIndex = resolvedIndex;
    if (isMounted()) setState(() {});

    _scheduleLockTimeout(gen);

    final isAudio = isAudioProvider();
    final isNovel = isNovelProvider();
    final isComic = isComicProvider();

    final navigation = resolvedVideo
        ? HikerNavigation(kind: HikerNavKind.video, url: url)
        : HikerActionParser.parseNavigation(url, preferAudio: isAudio);
    final isEpisode = _episodes.any((ep) => ep['url'] == url || ep['primaryUrl'] == url) ||
        _detailItems.any((it) => it.url == url && EpisodeCluster.isPlayableEpisode(it));
    final isDeferred = const {'lazyRule', 'lazy', 'webLazyRule'}
        .contains(HikerActionParser.parseScriptAction(url)?.marker);
    final playAsAudio = navigation.kind == HikerNavKind.audio ||
        (isAudio && isEpisode && navigation.kind == HikerNavKind.unknown);
    final isVideoEpisode = isEpisode &&
        !isAudio &&
        !isNovel &&
        !isComic &&
        (navigation.kind == HikerNavKind.browser ||
            isDeferred ||
            navigation.kind == HikerNavKind.unknown);
    final isNovelItem = navigation.kind == HikerNavKind.novel ||
        (navigation.kind == HikerNavKind.unknown && isNovel && !playAsAudio);
    final isComicItem = navigation.kind == HikerNavKind.comic ||
        navigation.kind == HikerNavKind.pics ||
        (navigation.kind == HikerNavKind.unknown && isComic && !playAsAudio);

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
      _dispatchProtocolAction(url, title, index);
      return;
    }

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

    if (playAsAudio) {
      final playlist = [
        for (var i = 0; i < _episodes.length; i++)
          _audioTrack(_episodes[i]['url'] ?? '', _episodes[i]['title'] ?? '', episodeIndex: i),
      ];
      final track = isEpisode ? playlist[resolvedIndex] : _audioTrack(url, title);
      unawaited(
        HikerMediaRouter.openAudioWithNavigator(
          Navigator.of(context),
          track,
          playlist: playlist,
          initialPosition: initialPosition,
        ).whenComplete(_unlock),
      );
      return;
    }

    VideoPipSession? pipSessionToRestore;
    if (VideoPipManager.instance.hasActivePip) {
      final curSession = VideoPipManager.instance.session;
      if (curSession != null &&
          (curSession.detailUrl == cleanTargetUrl || curSession.detailUrl == rawTargetUrl) &&
          curSession.currentEpIndex == resolvedIndex) {
        pipSessionToRestore = VideoPipManager.instance.takeSession();
      }
    }

    final cleanRootTitle = HikerRichText.getPlainText(rootItem.title).trim();
    final epTitle = (isEpisode && resolvedIndex < _episodes.length)
        ? HikerRichText.getPlainText(_episodes[resolvedIndex]['title'] ?? '').trim()
        : HikerRichText.getPlainText(title).trim();
    final effectivePlayerTitle = (cleanRootTitle.isNotEmpty &&
            epTitle.isNotEmpty &&
            !epTitle.contains(cleanRootTitle))
        ? '$cleanRootTitle - $epTitle'
        : (title.trim().isNotEmpty ? title : cleanRootTitle);

    final mergedDetailExtra = <String, dynamic>{
      ...rootItem.extra,
      if (_resolvedCoverUrl != null) '__coverUrl': _resolvedCoverUrl,
      if (rootItem.desc != null && rootItem.desc!.trim().isNotEmpty) '__desc': rootItem.desc!.trim(),
    };

    final resolvedDetailUrl = rawTargetUrl.trim().isNotEmpty ? rawTargetUrl : cleanTargetUrl;
    final effectiveVideoUrl = navigation.kind == HikerNavKind.video ? navigation.url : url;
    final effectiveSourceUrl = (isEpisode && resolvedIndex < _episodes.length)
        ? (_episodes[resolvedIndex]['url'] ?? url)
        : url;

    final allowInline = (canHostInlineProvider != null
            ? canHostInlineProvider!()
            : (AppSettings.instance.isAggregationEnabledForRule(rule.title) &&
                !AppSettings.isExplicitNonVideoRule(rule))) &&
        onInlinePlayVideo != null &&
        !DeviceProfile.isTv(context);
    if (allowInline) {
      onInlinePlayVideo!(
        InlinePlaybackRequest(
          sessionKey: resolvedDetailUrl.isNotEmpty ? resolvedDetailUrl : cleanTargetUrl,
          videoUrl: effectiveVideoUrl,
          sourceUrl: effectiveSourceUrl,
          title: effectivePlayerTitle,
          seriesTitle: cleanRootTitle.isNotEmpty ? cleanRootTitle : null,
          ruleTitle: rule.title,
          detailUrl: resolvedDetailUrl,
          detailInlineRule: (effectiveInlineRule != null && effectiveInlineRule!.trim().isNotEmpty)
              ? effectiveInlineRule!.trim()
              : null,
          detailExtra: mergedDetailExtra.isNotEmpty ? mergedDetailExtra : null,
          episodes: _episodes,
          initialEpisodeIndex: resolvedIndex,
          initialPosition: (initialPosition != null && initialPosition > Duration.zero) ? initialPosition : null,
          restoredSession: pipSessionToRestore,
        ),
      );
      Future<void>.delayed(const Duration(milliseconds: 220), () {
        if (gen == _lockGeneration && isOpeningMedia) _unlock();
      });
      return;
    }

    PlayerLaunchGuard.pushNamedVideoPlayer(
      context,
      arguments: {
        'videoUrl': effectiveVideoUrl,
        'sourceUrl': effectiveSourceUrl,
        'title': effectivePlayerTitle,
        if (cleanRootTitle.isNotEmpty) 'seriesTitle': cleanRootTitle,
        'ruleTitle': rule.title,
        'detailUrl': resolvedDetailUrl,
        if (effectiveInlineRule != null && effectiveInlineRule!.trim().isNotEmpty)
          'detailInlineRule': effectiveInlineRule!.trim(),
        if (mergedDetailExtra.isNotEmpty) 'detailExtra': mergedDetailExtra,
        'episodes': _episodes,
        'initialEpisodeIndex': resolvedIndex,
        if (initialPosition != null && initialPosition > Duration.zero)
          'initialPosition': initialPosition,
        if (pipSessionToRestore != null) 'restoredSession': pipSessionToRestore,
      },
    ).then((_) {
      _unlock();
      onMediaReturned?.call();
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

  void _scheduleLockTimeout([int? gen]) {
    Future.delayed(const Duration(seconds: 12), () {
      if (isMounted() && isOpeningMedia && (gen == null || gen == _lockGeneration)) {
        _unlock();
      }
    });
  }

  void _unlock() {
    if (isMounted()) {
      setState(() {
        isOpeningMedia = false;
        openingEpisodeIndex = null;
      });
    }
  }

  void _dispatchProtocolAction(String url, String title, int index) {
    var routedToPlayer = false;
    final resolvedIndex = _resolveEpisodeIndex(url, title, index);
    final isEpisode = _episodes.any((ep) => ep['url'] == url || ep['primaryUrl'] == url);
    final extraContext = <String, dynamic>{
      if (isEpisode && _episodes.isNotEmpty) ...{
        '__comicChapters': _readerChapters(url, title, true),
        '__comicSeriesTitle': rootItem.title,
        '__comicEpisodeTitle': resolvedIndex < _episodes.length ? (_episodes[resolvedIndex]['title'] ?? title) : title,
        '__comicEpisodeIndex': resolvedIndex,
        '__comicDetailUrl': cleanTargetUrl,
      },
    };
    final matchedItem = _detailItems.where((it) => it.url == url).firstOrNull;
    final dispatchItem = (matchedItem ?? RuleItem(title: title, url: url)).copyWith(
      img: (matchedItem?.img != null && matchedItem!.img!.trim().isNotEmpty) ? matchedItem.img : _resolvedCoverUrl,
      extra: {...?matchedItem?.extra, ...extraContext},
    );
    HikerActionDispatcher.dispatchClick(
      context: context,
      item: dispatchItem,
      rule: rule,
      onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v),
      onRefresh: onRefreshDetail,
      onUpdateItems: onUpdateDetailItems,
      onUiAction: (action) {
        if (onUiActions != null) {
          onUiActions!([action]);
        } else {
          onUpdateDetailItems(HikerUiActions.applyActions(_detailItems, [action]));
        }
      },
      onPlayVideo: (playUrl, playTitle) {
        routedToPlayer = true;
        navigateToMedia(url: playUrl, title: playTitle, index: index, resolvedVideo: true);
      },
      currentUrl: cleanTargetUrl,
      currentItems: _detailItems,
    ).whenComplete(() {
      if (!routedToPlayer && PlayerLaunchGuard.activeVideoRouteCount == 0 && isOpeningMedia) {
        _unlock();
      }
    });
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
          if (i < _clusteredEpisodes.length) 'extra': _clusteredEpisodes[i].primaryItem.extra,
        },
    ];
  }

  AudioTrack _audioTrack(String url, String title, {int? episodeIndex}) {
    final item = episodeIndex != null && episodeIndex < _clusteredEpisodes.length
        ? _clusteredEpisodes[episodeIndex].primaryItem
        : null;
    final cleanSeries = HikerRichText.getPlainText(rootItem.title).replaceFirst(RegExp(r'^剧名[:：]\s*'), '').trim();
    final audiobook = AudioQueueCluster.isAudiobookContext(
      rule: rule,
      albumTitle: cleanSeries,
      detailUrl: cleanTargetUrl,
    );
    return AudioTrack(
      id: url,
      title: AudioMetadataCleaner.cleanTitle(title, fallbackTitle: cleanSeries),
      artist: AudioMetadataCleaner.cleanArtist(cleanSeries, fallbackArtist: rule.title),
      album: audiobook && cleanSeries.isNotEmpty ? cleanSeries : null,
      url: url,
      coverUrl: _resolvedCoverUrl,
      isAudiobook: audiobook,
      bookId: audiobook && cleanTargetUrl.isNotEmpty ? cleanTargetUrl : null,
      chapterIndex: episodeIndex,
      ruleTitle: rule.title,
      rule: rule,
      detailUrl: cleanTargetUrl,
      sourceUrl: url,
      pageParams: HikerActionDispatcher.extractPageParams(
        item,
        cleanTargetUrl,
        jsEngineProvider()?.pageParams,
      ),
    );
  }
}
