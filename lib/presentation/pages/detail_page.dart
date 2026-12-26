import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/agent/agent_context_registry.dart';
import '../../core/browser/hiker_browser_service.dart';
import '../../core/config/app_settings.dart';
import '../../core/database/app_database.dart';
import '../../core/history/history_episode_snapshot.dart';
import '../../core/device/device_profile.dart';
import '../../core/navigation/safe_navigator.dart';
import '../../core/router/hiker_page_flags.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../components/hiker_rich_text.dart';
import '../components/player/immersive_back_button.dart';
import 'detail/detail_auto_play_resolver.dart';
import 'detail/detail_batch_download_sheet.dart';
import 'detail/detail_body_view.dart';
import 'detail/detail_playback_router.dart';
import 'detail/detail_rule_loader.dart';
import 'downloads_page.dart';
import 'player/docked_cinema_poster_stage.dart';
import 'player/docked_player_stage.dart';
import 'player/inline_player_bridge.dart';
import 'player_page.dart';

/// 移动端沉浸式影视二级详情页 (选集矩阵 + 收藏夹 + 换线切换)
class DetailPage extends StatefulWidget {
  final HikerRule rule;
  final RuleItem item;
  final String targetUrl;
  final String? inlineRule;
  final String? autoPlayEpisodeTitle;
  final int? initialProgress;
  final List<Map<String, String>>? fallbackEpisodes;
  final int fallbackEpisodeIndex;
  final String? fallbackVideoUrl;

  const DetailPage({
    super.key,
    required this.rule,
    required this.item,
    required this.targetUrl,
    this.inlineRule,
    this.autoPlayEpisodeTitle,
    this.initialProgress,
    this.fallbackEpisodes,
    this.fallbackEpisodeIndex = 0,
    this.fallbackVideoUrl,
  });

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  bool _isFavorite = false;
  bool _isEpisodesReversed = false;
  late String _cleanTargetUrl;
  String? _effectiveInlineRule;
  InlinePlaybackRequest? _inlinePlayback;
  final InlinePlayerBridge _inlineBridge = InlinePlayerBridge();
  int? _playingEpisodeIndex;
  bool _hasTriggeredAutoEnterPlay = false;
  DetailAutoPlayTarget? _resumeTarget;

  late final DetailRuleLoader _loader;
  late final DetailPlaybackRouter _router;

  @override
  void initState() {
    super.initState();
    _cleanTargetUrl = widget.targetUrl;
    _effectiveInlineRule = widget.inlineRule;
    if (_cleanTargetUrl.contains('@rule=')) {
      final parts = _cleanTargetUrl.split('@rule=');
      _cleanTargetUrl = parts[0].trim();
      if ((_effectiveInlineRule == null || _effectiveInlineRule!.isEmpty) && parts.length > 1) {
        _effectiveInlineRule = parts.sublist(1).join('@rule=').trim();
      }
    }

    _loader = DetailRuleLoader(
      rule: widget.rule,
      rootItem: widget.item,
      cleanTargetUrl: _cleanTargetUrl,
      effectiveInlineRule: _effectiveInlineRule,
      autoPlayEpisodeTitle: widget.autoPlayEpisodeTitle,
      initialProgress: widget.initialProgress,
      fallbackEpisodes: widget.fallbackEpisodes,
      fallbackEpisodeIndex: widget.fallbackEpisodeIndex,
      fallbackVideoUrl: widget.fallbackVideoUrl,
      setState: (fn) {
        if (mounted) setState(fn);
      },
      isMounted: () => mounted,
      onAutoPlayMatched: ({required url, required title, int index = 0, Duration? initialPosition}) {
        _router.navigateToMedia(url: url, title: title, index: index, initialPosition: initialPosition);
      },
    );

    _router = DetailPlaybackRouter(
      contextProvider: () => context,
      isMounted: () => mounted,
      rule: widget.rule,
      rootItem: widget.item,
      rawTargetUrl: widget.targetUrl,
      cleanTargetUrl: _cleanTargetUrl,
      effectiveInlineRule: _effectiveInlineRule,
      detailItemsProvider: () => _loader.detailItems,
      episodesProvider: () => _loader.episodes,
      clusteredEpisodesProvider: () => _loader.clusteredEpisodes,
      jsEngineProvider: () => _loader.jsEngine,
      isAudioProvider: () => _loader.isAudio,
      isNovelProvider: () => _loader.isNovel,
      isComicProvider: () => _loader.isComic,
      setState: (fn) {
        if (mounted) setState(fn);
      },
      onRefreshDetail: _loader.loadDetail,
      onUpdateDetailItems: _loader.updateDetailItems,
      onUiActions: _loader.applyUiActions,
      onInlinePlayVideo: _handleInlinePlayVideo,
      canHostInlineProvider: () => mounted && _canUseCinemaTheater(context),
      onMediaReturned: () => unawaited(_refreshHistoryResume(preferDb: true)),
    );

    _checkFavorite();
    unawaited(_loadAndMaybeAutoStart());
    _registerDetailAgentHandle();
  }

  String get _effectiveSeriesTitle =>
      HikerRichText.getPlainText(_loader.pageTitle ?? widget.item.title).trim();

  Future<void> _refreshHistoryResume({bool preferDb = false}) async {
    final target = await DetailAutoPlayResolver.resolveDetailTarget(
      ruleTitle: widget.rule.title, detailUrl: _cleanTargetUrl, episodes: _loader.episodes,
      seriesTitle: _effectiveSeriesTitle,
      explicitEpisodeTitle: widget.autoPlayEpisodeTitle, explicitProgress: widget.initialProgress,
      fallbackEpisodeIndex: widget.fallbackEpisodeIndex, findMatchingEpisodeIndex: _loader.findMatchingEpisodeIndex,
      preferDbHistory: preferDb,
    );
    if (mounted) setState(() => _resumeTarget = (target != null && target.fromHistory) ? target : null);
  }

  Future<void> _loadAndMaybeAutoStart() async {
    await _loader.loadDetail();
    await _refreshHistoryResume();
    if (!mounted ||
        _hasTriggeredAutoEnterPlay ||
        _loader.hasAutoPlayedFromHistory ||
        _inlinePlayback != null ||
        !AppSettings.instance.autoPlayOnDetailEnter ||
        AppSettings.isExplicitNonVideoRule(widget.rule) ||
        _loader.isNovel ||
        _loader.isComic ||
        _loader.isAudio ||
        !_loader.isSeriesDetailMode ||
        _loader.episodes.isEmpty ||
        DetailBodyView.isStandaloneWebview(
          rootItem: widget.item,
          detailItems: _loader.detailItems,
          cleanTargetUrl: _cleanTargetUrl,
        )) {
      return;
    }
    _hasTriggeredAutoEnterPlay = true;
    final target = await DetailAutoPlayResolver.resolveDetailTarget(
      ruleTitle: widget.rule.title,
      detailUrl: _cleanTargetUrl,
      episodes: _loader.episodes,
      seriesTitle: _effectiveSeriesTitle,
      explicitEpisodeTitle: widget.autoPlayEpisodeTitle,
      explicitProgress: widget.initialProgress,
      fallbackEpisodeIndex: widget.fallbackEpisodeIndex,
      findMatchingEpisodeIndex: _loader.findMatchingEpisodeIndex,
    );
    if (!mounted || target == null || _router.isOpeningMedia) return;
    _router.navigateToMedia(
      url: target.url,
      title: '${widget.item.title} - ${target.episodeTitle}',
      index: target.episodeIndex,
      initialPosition: target.initialPosition,
    );
  }

  void _registerDetailAgentHandle() {
    AgentContextRegistry.instance.register(AgentPageHandle(
      token: 'detail_$_cleanTargetUrl',
      route: '/detail',
      ruleTitle: widget.rule.title,
      seriesTitle: widget.item.title,
      detailUrl: _cleanTargetUrl,
      isFavorite: _isFavorite,
      onToggleFavorite: (mode) async {
        final target = mode == 'add' ? true : (mode == 'remove' ? false : !_isFavorite);
        if (target != _isFavorite) await _toggleFavorite();
        return _isFavorite;
      },
      onPlayEpisode: (epQuery) async => _playEpisodeByQuery(epQuery),
    ));
  }

  bool _playEpisodeByQuery(String epQuery) {
    final eps = _loader.episodes;
    if (eps.isEmpty || _router.isOpeningMedia) return false;
    final idx = DetailAutoPlayResolver.matchAgentEpisodeIndex(eps, epQuery, _loader.findMatchingEpisodeIndex);
    final ep = (idx >= 0 && idx < eps.length) ? eps[idx] : null;
    final epUrl = ep?['url'] ?? '';
    if (epUrl.isEmpty) return false;
    _router.navigateToMedia(url: epUrl, title: '${widget.item.title} - ${ep!['title'] ?? ''}', index: idx);
    return true;
  }

  Future<void> _checkFavorite() async {
    final fav = await AppDatabase.instance.isFavorite(_cleanTargetUrl);
    if (mounted) {
      setState(() => _isFavorite = fav);
      AgentContextRegistry.instance.updateMetadata('detail_$_cleanTargetUrl', isFavorite: fav);
    }
  }

  Future<void> _toggleFavorite() async {
    if (_isFavorite) {
      await AppDatabase.instance.removeFavorite(_cleanTargetUrl);
      if (mounted) {
        setState(() => _isFavorite = false);
        AgentContextRegistry.instance.updateMetadata('detail_$_cleanTargetUrl', isFavorite: false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已从收藏夹移除')));
      }
    } else {
      await AppDatabase.instance.addFavorite(
        id: _cleanTargetUrl,
        ruleTitle: widget.rule.title,
        title: widget.item.title,
        detailUrl: _cleanTargetUrl,
        picUrl: HistoryEpisodeSnapshot.resolveDetailCoverUrl(widget.item, _loader.detailItems),
      );
      if (mounted) {
        setState(() => _isFavorite = true);
        AgentContextRegistry.instance.updateMetadata('detail_$_cleanTargetUrl', isFavorite: true);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('❤️ 已成功加入收藏夹')));
      }
    }
  }

  void _playFirstEpisode() {
    if (_router.isOpeningMedia) return;
    final resume = _resumeTarget;
    final fallbackPos = (widget.initialProgress ?? 0) > 3 ? Duration(seconds: widget.initialProgress!) : null;
    if (_loader.episodes.isNotEmpty) {
      final idx = (resume != null && resume.episodeIndex >= 0 && resume.episodeIndex < _loader.episodes.length)
          ? resume.episodeIndex : 0;
      final ep = _loader.episodes[idx];
      _router.navigateToMedia(
        url: ep['url'] ?? '',
        title: '${widget.item.title} - ${ep['title'] ?? ''}',
        index: idx,
        initialPosition: resume?.initialPosition ?? fallbackPos,
      );
      return;
    }
    _router.navigateToMedia(url: _cleanTargetUrl, title: widget.item.title, index: 0, initialPosition: fallbackPos);
  }

  void _handleInlinePlayVideo(InlinePlaybackRequest req) {
    if (!mounted) return;
    final idx = req.initialEpisodeIndex;
    final reqEps = req.episodes ?? const <Map<String, String>>[];
    final epTitle = (idx >= 0 && idx < reqEps.length) ? (reqEps[idx]['title'] ?? '') : '';
    final target = DetailAutoPlayTarget(
      episodeIndex: idx, url: req.videoUrl, episodeTitle: epTitle, initialPosition: req.initialPosition, fromHistory: true,
    );
    setState(() {
      _inlinePlayback = (_inlinePlayback != null && _inlineBridge.isAttached)
          ? req.copyWithEpisode(
              videoUrl: req.videoUrl, sourceUrl: req.sourceUrl, title: req.title,
              episodes: req.episodes, initialEpisodeIndex: idx, initialPosition: req.initialPosition,
            )
          : req;
      if (_inlinePlayback != null && _inlineBridge.isAttached) {
        _inlineBridge.switchEpisode(idx, req.videoUrl, episodes: req.episodes, title: req.title, sourceUrl: req.sourceUrl, initialPosition: req.initialPosition);
      }
      _playingEpisodeIndex = idx;
      _resumeTarget = target;
    });
  }

  void _openDownloads() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DownloadsPage()));

  void _openCaptchaModal() => DetailBodyView.openCaptchaModal(
        context, cleanTargetUrl: _cleanTargetUrl, rule: widget.rule,
        launchCaptcha: (target) => HikerBrowserService.instance.openCaptchaModal(
          context, url: target, ruleTitle: widget.rule.title, ua: widget.rule.ua, onVerified: _loader.loadDetail,
        ),
      );

  @override
  void dispose() {
    AgentContextRegistry.instance.unregister('detail_$_cleanTargetUrl');
    unawaited(_loader.jsEngine?.dispatchLifecycleEvent('onClose'));
    _loader.dispose();
    super.dispose();
  }

  bool _canUseCinemaTheater(BuildContext context) {
    final flags = HikerPageFlags.parse(_cleanTargetUrl);
    final aggForRule = AppSettings.instance.isAggregationEnabledForRule(widget.rule.title);
    final isNonVideoMode = AppSettings.isExplicitNonVideoRule(widget.rule) ||
        _loader.isNovel || _loader.isComic || _loader.isAudio || flags.readTheme || flags.gameTheme ||
        DetailBodyView.isStandaloneWebview(rootItem: widget.item, detailItems: _loader.detailItems, cleanTargetUrl: _cleanTargetUrl);
    return aggForRule && !DeviceProfile.isTv(context) && !isNonVideoMode &&
        (_loader.isLoading ? AppSettings.isLikelyVideoOrAnimeRule(widget.rule) : _loader.isSeriesDetailMode);
  }

  @override
  Widget build(BuildContext context) {
    final inlineReq = _inlinePlayback;
    final hasInlinePlayer = inlineReq != null && !DeviceProfile.isTv(context);
    final useCinemaTheater = _canUseCinemaTheater(context);

    final contentStack = Stack(
      children: [
        _loader.isLoading
            ? const Center(child: CircularProgressIndicator())
            : _loader.errorMessage != null
                ? Center(child: Text('详情加载失败: ${_loader.errorMessage}'))
                : DetailBodyView(
                    rule: widget.rule,
                    rootItem: HistoryEpisodeSnapshot.withResolvedCover(widget.item, _loader.detailItems),
                    cleanTargetUrl: _cleanTargetUrl,
                    pageTitle: _loader.pageTitle,
                    detailItems: _loader.detailItems,
                    episodes: _loader.episodes,
                    clusteredEpisodes: _loader.clusteredEpisodes,
                    maxLineCount: _loader.maxLineCount,
                    isSeriesDetailMode: _loader.isSeriesDetailMode,
                    isSnapshotFallback: _loader.usedSnapshotFallback,
                    isFavorite: _isFavorite,
                    isNovel: _loader.isNovel,
                    isComic: _loader.isComic,
                    isAudio: _loader.isAudio,
                    isEpisodesReversed: _isEpisodesReversed,
                    isOpeningMedia: _router.isOpeningMedia,
                    openingEpisodeIndex: _router.openingEpisodeIndex,
                    playingEpisodeIndex: _playingEpisodeIndex,
                    isInlinePlayerActive: useCinemaTheater,
                    autoPlayEpisodeTitle: widget.autoPlayEpisodeTitle,
                    initialProgress: widget.initialProgress,
                    resumeEpisodeIndex: _resumeTarget?.episodeIndex,
                    resumeEpisodeTitle: _resumeTarget?.episodeTitle,
                    resumeProgressSeconds: _resumeTarget?.initialPosition?.inSeconds,
                    findMatchingEpisodeIndex: _loader.findMatchingEpisodeIndex,
                    onRefresh: _loader.loadDetail,
                    onToggleFavorite: _toggleFavorite,
                    onPlayFirstEpisode: _playFirstEpisode,
                    onOpenDownloads: _openDownloads,
                    onOpenCaptcha: _openCaptchaModal,
                    onToggleReversed: () => setState(() => _isEpisodesReversed = !_isEpisodesReversed),
                    onOpenBatchDownload: () => DetailBatchDownloadSheet.show(
                      context: context,
                      episodes: _loader.episodes,
                      ruleTitle: widget.rule.title,
                      seriesTitle: widget.item.title,
                    ),
                    onToggleMultiLineAggregation: () async {
                      final current = AppSettings.instance.isAggregationEnabledForRule(widget.rule.title);
                      await AppSettings.instance.setRuleAggregationOverride(widget.rule.title, !current);
                      if (current && mounted) {
                        setState(() {
                          _inlinePlayback = null;
                          _playingEpisodeIndex = null;
                        });
                      }
                      await _loader.refreshAfterAggregationToggle();
                      await _refreshHistoryResume(preferDb: true);
                    },
                    onSelectEpisode: ({required url, required title, required index, initialPosition}) =>
                        _router.navigateToMedia(url: url, title: title, index: index, initialPosition: initialPosition),
                    onItemTap: _router.dispatchItemClick,
                    onPlayDetectedMedia: _router.playDetectedMedia,
                    onItemLongPress: _router.showDetailItemMenu,
                  ),
        if (_router.isOpeningMedia) DetailBodyView.buildOpeningMediaPill(context),
      ],
    );

    final playingEpTitle = (hasInlinePlayer &&
            _playingEpisodeIndex != null &&
            _playingEpisodeIndex! >= 0 &&
            _playingEpisodeIndex! < _loader.episodes.length)
        ? HikerRichText.getPlainText(_loader.episodes[_playingEpisodeIndex!]['title'] ?? '').trim()
        : '';
    final stageStatusLabel = hasInlinePlayer
        ? (playingEpTitle.isNotEmpty ? '正在播放 · $playingEpTitle' : '正在播放当前剧集')
        : (_loader.isLoading ? '正在加载详情与选集...' : '影院舞台就绪 · 点击上方或下方选集开播');

    final Widget stageWidget = AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      reverseDuration: Duration.zero,
      transitionBuilder: DockedDetailSplitHost.buildSmoothStageTransition,
      child: hasInlinePlayer
          ? PlayerPage(
              key: ValueKey('detail_inline_${inlineReq.sessionKey}'),
              videoUrl: inlineReq.videoUrl,
              sourceUrl: inlineReq.sourceUrl,
              title: inlineReq.title,
              seriesTitle: inlineReq.seriesTitle,
              ruleTitle: inlineReq.ruleTitle,
              detailUrl: inlineReq.detailUrl,
              detailInlineRule: inlineReq.detailInlineRule,
              detailExtra: inlineReq.detailExtra,
              episodes: inlineReq.episodes,
              initialEpisodeIndex: inlineReq.initialEpisodeIndex,
              initialPosition: inlineReq.initialPosition,
              restoredSession: inlineReq.restoredSession,
              embeddedMode: true,
              inlineBridge: _inlineBridge,
              onEmbeddedBack: () => Navigator.of(context).maybePop(),
              onEmbeddedClose: () {
                if (mounted) {
                  setState(() {
                    _inlinePlayback = null;
                    _playingEpisodeIndex = null;
                  });
                  unawaited(_refreshHistoryResume(preferDb: true));
                }
              },
              onEpisodeChanged: (idx) {
                if (!mounted) return;
                setState(() => _playingEpisodeIndex = idx);
                if (idx >= 0 && idx < _loader.episodes.length) {
                  final ep = _loader.episodes[idx];
                  _resumeTarget = DetailAutoPlayTarget(
                    episodeIndex: idx,
                    url: ep['url'] ?? '',
                    episodeTitle: ep['title'] ?? '',
                    fromHistory: true,
                  );
                }
              },
            )
          : DockedCinemaPosterStage(
              key: const ValueKey('detail_cinema_poster_stage'),
              coverUrl: widget.item.img,
              title: _loader.pageTitle ?? widget.item.title,
              episodeCount: _loader.episodes.length,
              isLoading: _loader.isLoading,
              onBack: () => Navigator.of(context).maybePop(),
              onPlay: _loader.errorMessage == null ? _playFirstEpisode : null,
              trailingActions: [
                IconButton(icon: Icon(_isFavorite ? Icons.favorite : Icons.favorite_border, color: _isFavorite ? Colors.redAccent : Colors.white, size: 20), tooltip: _isFavorite ? '取消收藏' : '加入收藏', visualDensity: VisualDensity.compact, onPressed: _toggleFavorite),
                IconButton(icon: const Icon(Icons.refresh_rounded, color: Colors.white, size: 20), tooltip: '刷新', visualDensity: VisualDensity.compact, onPressed: _loader.loadDetail),
              ],
            ),
    );

    return PopScope(
      canPop: !hasInlinePlayer,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (hasInlinePlayer && _inlineBridge.handleBack()) return;
        SafeNavigator.safePop(context);
      },
      child: Scaffold(
        appBar: useCinemaTheater
            ? null
            : AppBar(
                leading: ImmersiveBackButton(onTap: () => Navigator.of(context).maybePop()),
                title: Text(
                  HikerRichText.getPlainText(_loader.pageTitle ?? widget.item.title),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                actions: [
                  IconButton(icon: const Icon(Icons.download_for_offline_outlined), tooltip: '离线管理', onPressed: _openDownloads),
                  Semantics(
                    label: _isFavorite ? '取消收藏' : '收藏这部剧',
                    button: true,
                    child: IconButton(icon: Icon(_isFavorite ? Icons.favorite : Icons.favorite_border, color: _isFavorite ? Colors.red : null), tooltip: _isFavorite ? '取消收藏' : '加入收藏', onPressed: _toggleFavorite),
                  ),
                  IconButton(icon: const Icon(Icons.security_outlined), tooltip: '网页过盾验证', onPressed: _openCaptchaModal),
                  IconButton(icon: const Icon(Icons.refresh), tooltip: '刷新', onPressed: _loader.loadDetail),
                ],
              ),
        body: useCinemaTheater
            ? DockedDetailSplitHost(
                player: stageWidget,
                detail: contentStack,
                coverUrl: widget.item.img,
                statusLabel: stageStatusLabel,
                episodeBadge: _loader.episodes.isNotEmpty ? '共 ${_loader.episodes.length} 集' : null,
                isLoading: _loader.isLoading,
              )
            : contentStack,
      ),
    );
  }
}
