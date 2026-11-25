import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/agent/agent_context_registry.dart';
import '../../core/agent/agent_fuzzy_matcher.dart';
import '../../core/browser/hiker_browser_service.dart';
import '../../core/config/app_settings.dart';
import '../../core/database/app_database.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../components/hiker_rich_text.dart';
import 'detail/detail_batch_download_sheet.dart';
import 'detail/detail_body_view.dart';
import 'detail/detail_playback_router.dart';
import 'detail/detail_rule_loader.dart';
import 'downloads_page.dart';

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
    );

    _checkFavorite();
    _loader.loadDetail();
    _registerDetailAgentHandle();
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
    final norm = AgentFuzzyMatcher.normalizeEpisode(epQuery);
    final idx = norm.isLatestOrLast
        ? eps.length - 1
        : norm.oneBasedIndex != null
            ? (norm.oneBasedIndex! - 1).clamp(0, eps.length - 1)
            : norm.relativeOffset != 0
                ? (norm.relativeOffset > 0 ? 1 : 0).clamp(0, eps.length - 1)
                : _loader.findMatchingEpisodeIndex(eps, epQuery);
    if (idx < 0 || idx >= eps.length) return false;
    final ep = eps[idx];
    final epUrl = ep['url'] ?? '';
    if (epUrl.isEmpty) return false;
    _router.navigateToMedia(url: epUrl, title: '${widget.item.title} - ${ep['title'] ?? ''}', index: idx);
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
        picUrl: widget.item.img,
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
    final initialPos = widget.initialProgress != null && widget.initialProgress! > 3
        ? Duration(seconds: widget.initialProgress!)
        : null;
    if (_loader.episodes.isNotEmpty) {
      _router.navigateToMedia(
        url: _loader.episodes.first['url'] ?? '',
        title: '${widget.item.title} - ${_loader.episodes.first['title'] ?? ''}',
        index: 0,
        initialPosition: initialPos,
      );
    } else {
      _router.navigateToMedia(
        url: _cleanTargetUrl,
        title: widget.item.title,
        index: 0,
        initialPosition: initialPos,
      );
    }
  }

  @override
  void dispose() {
    AgentContextRegistry.instance.unregister('detail_$_cleanTargetUrl');
    unawaited(_loader.jsEngine?.dispatchLifecycleEvent('onClose'));
    _loader.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          HikerRichText.getPlainText(_loader.pageTitle ?? widget.item.title),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.download_for_offline_outlined),
            tooltip: '离线管理',
            onPressed: () {
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DownloadsPage()));
            },
          ),
          Semantics(
            label: _isFavorite ? '取消收藏' : '收藏这部剧',
            button: true,
            child: IconButton(
              icon: Icon(_isFavorite ? Icons.favorite : Icons.favorite_border, color: _isFavorite ? Colors.red : null),
              tooltip: _isFavorite ? '取消收藏' : '加入收藏',
              onPressed: _toggleFavorite,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.security_outlined),
            tooltip: '网页过盾验证',
            onPressed: () => DetailBodyView.openCaptchaModal(
              context,
              cleanTargetUrl: _cleanTargetUrl,
              rule: widget.rule,
              launchCaptcha: (target) => HikerBrowserService.instance.openCaptchaModal(
                context,
                url: target,
                ruleTitle: widget.rule.title,
                ua: widget.rule.ua,
                onVerified: _loader.loadDetail,
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新',
            onPressed: _loader.loadDetail,
          ),
        ],
      ),
      body: Stack(
        children: [
          _loader.isLoading
              ? const Center(child: CircularProgressIndicator())
              : _loader.errorMessage != null
                  ? Center(child: Text('详情加载失败: ${_loader.errorMessage}'))
                  : DetailBodyView(
                      rule: widget.rule,
                      rootItem: widget.item,
                      cleanTargetUrl: _cleanTargetUrl,
                      pageTitle: _loader.pageTitle,
                      detailItems: _loader.detailItems,
                      episodes: _loader.episodes,
                      clusteredEpisodes: _loader.clusteredEpisodes,
                      maxLineCount: _loader.maxLineCount,
                      isSeriesDetailMode: _loader.isSeriesDetailMode,
                      isFavorite: _isFavorite,
                      isNovel: _loader.isNovel,
                      isComic: _loader.isComic,
                      isAudio: _loader.isAudio,
                      isEpisodesReversed: _isEpisodesReversed,
                      isOpeningMedia: _router.isOpeningMedia,
                      openingEpisodeIndex: _router.openingEpisodeIndex,
                      autoPlayEpisodeTitle: widget.autoPlayEpisodeTitle,
                      initialProgress: widget.initialProgress,
                      findMatchingEpisodeIndex: _loader.findMatchingEpisodeIndex,
                      onRefresh: _loader.loadDetail,
                      onToggleFavorite: _toggleFavorite,
                      onPlayFirstEpisode: _playFirstEpisode,
                      onToggleReversed: () => setState(() => _isEpisodesReversed = !_isEpisodesReversed),
                      onOpenBatchDownload: () => DetailBatchDownloadSheet.show(
                        context: context,
                        episodes: _loader.episodes,
                        ruleTitle: widget.rule.title,
                        seriesTitle: widget.item.title,
                      ),
                      onToggleMultiLineAggregation: () {
                        final newVal = !AppSettings.instance.enableMultiLineAggregation;
                        AppSettings.instance.setEnableMultiLineAggregation(newVal);
                        _loader.updateDetailItems(_loader.detailItems);
                      },
                      onSelectEpisode: ({required url, required title, required index, initialPosition}) =>
                          _router.navigateToMedia(url: url, title: title, index: index, initialPosition: initialPosition),
                      onItemTap: _router.dispatchItemClick,
                      onPlayDetectedMedia: _router.playDetectedMedia,
                      onItemLongPress: _router.showDetailItemMenu,
                    ),
          if (_router.isOpeningMedia) DetailBodyView.buildOpeningMediaPill(context),
        ],
      ),
    );
  }
}
