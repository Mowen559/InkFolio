import 'package:flutter/material.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../core/browser/hiker_browser_service.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import '../../core/engine/episode_cluster.dart';
import '../../core/engine/hiker_isolate_runner.dart';
import '../../core/engine/hiker_ui_actions.dart';
import '../../core/router/hiker_action.dart';
import '../../core/router/hiker_media_router.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../components/col_type_resolver.dart';
import '../components/col_types/interactive_input_tile.dart';
import '../components/hiker_embedded_webview.dart';
import '../components/hiker_rich_text.dart';
import 'detail/detail_batch_download_sheet.dart';
import 'detail/detail_episode_grid.dart';
import 'detail/detail_hero_header.dart';
import 'detail/detail_playback_router.dart';
import 'detail/detail_rule_loader.dart';
import 'downloads_page.dart';

/// 移动端沉浸式影视二级详情页 (选集矩阵 + 收藏夹 + 换线切换)
///
/// 业务逻辑委托至 [DetailRuleLoader] 与 [DetailPlaybackRouter]，本文件聚焦于详情页 UI 视口组装。
class DetailPage extends StatefulWidget {
  final HikerRule rule;
  final RuleItem item;
  final String targetUrl;
  final String? inlineRule;
  final String? autoPlayEpisodeTitle;

  const DetailPage({
    super.key,
    required this.rule,
    required this.item,
    required this.targetUrl,
    this.inlineRule,
    this.autoPlayEpisodeTitle,
  });

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  bool _isFavorite = false;
  bool _isEpisodesReversed = false;

  late String _cleanTargetUrl;
  String? _effectiveInlineRule;

  late final DetailRuleLoader _ruleLoader;
  late final DetailPlaybackRouter _playbackRouter;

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

    _ruleLoader = DetailRuleLoader(
      rule: widget.rule,
      rootItem: widget.item,
      cleanTargetUrl: _cleanTargetUrl,
      effectiveInlineRule: _effectiveInlineRule,
      autoPlayEpisodeTitle: widget.autoPlayEpisodeTitle,
      setState: (fn) {
        if (mounted) setState(fn);
      },
      isMounted: () => mounted,
      onAutoPlayMatched: ({required url, required title, int index = 0}) {
        _playbackRouter.navigateToMedia(url: url, title: title, index: index);
      },
    );

    _playbackRouter = DetailPlaybackRouter(
      contextProvider: () => context,
      rule: widget.rule,
      rootItem: widget.item,
      cleanTargetUrl: _cleanTargetUrl,
      detailItemsProvider: () => _ruleLoader.detailItems,
      episodesProvider: () => _ruleLoader.episodes,
      clusteredEpisodesProvider: () => _ruleLoader.clusteredEpisodes,
      jsEngineProvider: () => _ruleLoader.jsEngine,
      isAudioProvider: () => _isAudio,
      isNovelProvider: () => _isNovel,
      isComicProvider: () => _isComic,
      setState: (fn) {
        if (mounted) setState(fn);
      },
      onRefreshDetail: _ruleLoader.loadDetail,
      onUpdateDetailItems: (items) {
        if (mounted) setState(() => _ruleLoader.detailItems = items);
      },
    );

    _checkFavorite();
    _ruleLoader.loadDetail();
  }

  @override
  void dispose() {
    _ruleLoader.dispose();
    super.dispose();
  }

  Future<void> _checkFavorite() async {
    final fav = await AppDatabase.instance.isFavorite(_cleanTargetUrl);
    if (mounted) setState(() => _isFavorite = fav);
  }

  Future<void> _toggleFavorite() async {
    if (_isFavorite) {
      await AppDatabase.instance.removeFavorite(_cleanTargetUrl);
      setState(() => _isFavorite = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已从收藏夹移除')),
        );
      }
    } else {
      await AppDatabase.instance.addFavorite(
        id: _cleanTargetUrl,
        ruleTitle: widget.rule.title,
        title: widget.item.title,
        detailUrl: _cleanTargetUrl,
        picUrl: widget.item.img,
      );
      setState(() => _isFavorite = true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('❤️ 已成功加入收藏夹')),
        );
      }
    }
  }

  bool get _isSeriesDetailMode {
    if (_ruleLoader.detailItems.any((it) => it.colType == ArticleColType.input)) {
      return false;
    }
    final rawTitle = HikerRichText.getPlainText(_ruleLoader.pageTitle ?? widget.item.title).trim();
    if (rawTitle == '搜索' || rawTitle.contains('设置') || rawTitle.contains('管理') || rawTitle == '我的') {
      return false;
    }
    if (_ruleLoader.episodes.isEmpty) return false;
    if (_ruleLoader.episodes.length == 1) {
      final epTitle = _ruleLoader.episodes.first['title'] ?? '';
      if (epTitle == '搜索' || epTitle == '立即播放' || epTitle == '提交' || epTitle == '确定') {
        return false;
      }
      final hasCover = widget.item.img != null &&
          widget.item.img!.isNotEmpty &&
          !widget.item.img!.startsWith('hiker://');
      return hasCover;
    }
    return true;
  }

  bool get _isComic {
    final col = widget.rule.colType.toLowerCase();
    final title = (widget.rule.title + widget.item.title).toLowerCase();
    return col.contains('comic') || title.contains('漫画') || title.contains('comic');
  }

  bool get _isNovel {
    final col = widget.rule.colType.toLowerCase();
    final ruleType = (widget.rule.type ?? '').toLowerCase();
    final title = (widget.rule.title + widget.item.title).toLowerCase();
    return ruleType == 'read' ||
        col.contains('novel') ||
        col.contains('book') ||
        title.contains('小说') ||
        title.contains('阅读');
  }

  bool get _isAudio {
    return HikerMediaRouter.prefersAudio(widget.rule) ||
        RegExp(r'听书|有声书|音乐|电台').hasMatch(widget.item.title);
  }

  void _playFirstEpisode() {
    if (_playbackRouter.isOpeningMedia) return;
    if (_ruleLoader.episodes.isNotEmpty) {
      _playbackRouter.navigateToMedia(
        url: _ruleLoader.episodes.first['url']!,
        title: '${widget.item.title} - ${_ruleLoader.episodes.first['title']}',
        index: 0,
      );
    } else {
      _playbackRouter.navigateToMedia(
        url: _cleanTargetUrl,
        title: widget.item.title,
        index: 0,
      );
    }
  }

  void _openBatchDownloadSheet() {
    DetailBatchDownloadSheet.show(
      context: context,
      episodes: _ruleLoader.episodes,
      ruleTitle: widget.rule.title,
      seriesTitle: widget.item.title,
    );
  }

  void _openCaptchaModal() {
    String target = _cleanTargetUrl.startsWith('http')
        ? _cleanTargetUrl
        : (widget.rule.url.startsWith('http') ? widget.rule.url : '');
    if (target.contains('##')) {
      for (final p in target.split('##')) {
        if (p.startsWith('http://') || p.startsWith('https://')) {
          target = p;
          break;
        }
      }
    }
    if (!target.startsWith('http')) {
      final m = RegExp(r'https?://[a-zA-Z0-9.\-_]+').firstMatch(widget.rule.findRule ?? '');
      if (m != null) target = m.group(0)!;
    }
    if (target.startsWith('http')) {
      HikerBrowserService.instance.openCaptchaModal(
        context,
        url: target,
        ruleTitle: widget.rule.title,
        onVerified: _ruleLoader.loadDetail,
      );
    }
  }

  void _dispatchFlowItemClick(RuleItem it) {
    final targetUrl = (it.url ?? '').trim();
    if (it.colType == ArticleColType.input &&
        (targetUrl.isEmpty || targetUrl == 'hiker://empty')) {
      InteractiveInputTile.syncOnChange(
        it.extra['onChange']?.toString(),
        it.input ?? '',
        ruleTitle: widget.rule.title,
      );
      final nextAction = _ruleLoader.detailItems.cast<RuleItem?>().firstWhere(
        (candidate) {
          if (candidate == null || candidate == it) return false;
          final u = (candidate.url ?? '').trim();
          if (u.isEmpty || u == 'hiker://empty') return false;
          if (candidate.colType == ArticleColType.pic1Full ||
              candidate.colType == ArticleColType.pic1Center) {
            return false;
          }
          return u.contains('@lazyRule=') ||
              u.contains('@rule=') ||
              u.contains('toast://') ||
              u.startsWith('http');
        },
        orElse: () => null,
      );
      if (nextAction != null) {
        _dispatchFlowItemClick(nextAction);
        return;
      }
    }

    HikerActionDispatcher.dispatchClick(
      context: context,
      item: it,
      rule: widget.rule,
      onVarChanged: (k, v) =>
          HikerIsolateRunner.enqueueVarWrite(k, v, widget.rule.title),
      onRefresh: _ruleLoader.loadDetail,
      onBack: (refresh) {
        if (refresh) {
          _ruleLoader.loadDetail();
        } else if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      },
      onUpdateItems: (items) {
        if (mounted) setState(() => _ruleLoader.detailItems = items);
      },
      onUiAction: (action) {
        if (mounted) {
          setState(() {
            _ruleLoader.detailItems = HikerUiActions.applyActions(_ruleLoader.detailItems, [action]);
          });
        }
      },
      onPlayVideo: (url, title) =>
          _playbackRouter.navigateToMedia(url: url, title: title, resolvedVideo: true),
      currentUrl: _cleanTargetUrl,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          HikerRichText.getPlainText(_ruleLoader.pageTitle ?? widget.item.title),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.download_for_offline_outlined),
            tooltip: '离线管理',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const DownloadsPage()),
              );
            },
          ),
          IconButton(
            icon: Icon(
              _isFavorite ? Icons.favorite : Icons.favorite_border,
              color: _isFavorite ? Colors.red : null,
            ),
            tooltip: _isFavorite ? '取消收藏' : '加入收藏',
            onPressed: _toggleFavorite,
          ),
          IconButton(
            icon: const Icon(Icons.security_outlined),
            tooltip: '网页过盾验证',
            onPressed: _openCaptchaModal,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新',
            onPressed: _ruleLoader.loadDetail,
          ),
        ],
      ),
      body: Stack(
        children: [
          _ruleLoader.isLoading
              ? _buildDetailLoadingView(context)
              : _ruleLoader.errorMessage != null
                  ? Center(child: Text('详情加载失败: ${_ruleLoader.errorMessage}'))
                  : _buildDetailContent(context),
          if (_playbackRouter.isOpeningMedia) _buildOpeningMediaToast(context),
        ],
      ),
    );
  }

  Widget _buildDetailLoadingView(BuildContext context) {
    final theme = Theme.of(context);
    final title = HikerRichText.getPlainText(_ruleLoader.pageTitle ?? widget.item.title).trim();
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SpinKitFadingCircle(
              color: theme.colorScheme.primary,
              size: 46,
            ),
            const SizedBox(height: 18),
            if (title.isNotEmpty) ...[
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: theme.textTheme.titleMedium?.color,
                ),
              ),
              const SizedBox(height: 6),
            ],
            Text(
              '正在加载详情内容与选集...',
              style: TextStyle(fontSize: 13, color: theme.hintColor),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOpeningMediaToast(BuildContext context) {
    return Positioned(
      bottom: 24,
      left: 20,
      right: 20,
      child: Center(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.0, end: 1.0),
          duration: const Duration(milliseconds: 220),
          builder: (context, value, child) => Opacity(
            opacity: value,
            child: Transform.translate(
              offset: Offset(0, 10 * (1 - value)),
              child: child,
            ),
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.88),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: Theme.of(context).colorScheme.primary.withOpacity(0.55),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: Theme.of(context).colorScheme.primary.withOpacity(0.28),
                  blurRadius: 16,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 10),
                const Text(
                  '正在解析播放直链，即将起播...',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDetailContent(BuildContext context) {
    final items = _ruleLoader.detailItems;
    final isSingleWebview = items.length == 1 && items.first.colType == ArticleColType.x5WebviewSingle;
    final isFloatWebview = items.any((it) =>
        it.colType == ArticleColType.x5WebviewSingle &&
        it.desc != null &&
        !it.desc!.contains('list&&') &&
        it.desc!.contains('float'));
    final isItemWebview = widget.item.colType == ArticleColType.x5WebviewSingle;

    if (isSingleWebview || isFloatWebview || isItemWebview) {
      final webItem = isSingleWebview
          ? items.first
          : items.firstWhere(
              (it) => it.colType == ArticleColType.x5WebviewSingle,
              orElse: () => widget.item,
            );
      final targetWebUrl = (webItem.url ?? _cleanTargetUrl).trim();
      if (targetWebUrl.startsWith('http://') || targetWebUrl.startsWith('https://')) {
        return HikerEmbeddedWebview(
          url: targetWebUrl,
          ruleTitle: _ruleLoader.pageTitle ?? widget.item.title,
          extra: webItem.extra,
          onMediaDetected: (streamUrl) => _playbackRouter.playDetectedMedia(
            streamUrl,
            _ruleLoader.pageTitle ?? widget.item.title,
          ),
        );
      }
    }

    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);

    if (_isSeriesDetailMode) {
      return Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: isTv ? 1400 : (isExpanded ? 1100 : double.infinity),
          ),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              DetailHeroHeader(
                item: widget.item,
                rule: widget.rule,
                isFavorite: _isFavorite,
                isNovel: _isNovel,
                isComic: _isComic,
                isAudio: _isAudio,
                isOpeningMedia: _playbackRouter.isOpeningMedia,
                openingEpisodeIndex: _playbackRouter.openingEpisodeIndex,
                episodes: _ruleLoader.episodes,
                onToggleFavorite: _toggleFavorite,
                onPlayFirstEpisode: _playFirstEpisode,
              ),
              const SizedBox(height: 20),
              DetailEpisodeGrid(
                episodes: _ruleLoader.episodes,
                isEpisodesReversed: _isEpisodesReversed,
                maxLineCount: _ruleLoader.maxLineCount,
                isNovel: _isNovel,
                isComic: _isComic,
                isAudio: _isAudio,
                isOpeningMedia: _playbackRouter.isOpeningMedia,
                openingEpisodeIndex: _playbackRouter.openingEpisodeIndex,
                onToggleReversed: () => setState(() => _isEpisodesReversed = !_isEpisodesReversed),
                onOpenBatchDownload: _openBatchDownloadSheet,
                onSelectEpisode: (ep, realIndex) {
                  final cleanTitle = HikerRichText.getPlainText(ep['title'] ?? '${realIndex + 1}');
                  _playbackRouter.navigateToMedia(
                    url: ep['url']!,
                    title: '${HikerRichText.getPlainText(widget.item.title)} - $cleanTitle',
                    index: realIndex,
                  );
                },
              ),
              _buildRemainingFlowGrid(context),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _ruleLoader.loadDetail,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.symmetric(horizontal: isExpanded ? 24 : 14, vertical: 10),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: isTv ? 1680 : double.infinity),
            child: LayoutBuilder(
              builder: (lbCtx, constraints) => StaggeredGrid.count(
                crossAxisCount: ColTypeResolver.gridCrossAxisCount,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                children: ColTypeResolver.buildFlowTiles(
                  context: context,
                  items: items,
                  availableWidth: constraints.maxWidth,
                  onItemTap: _dispatchFlowItemClick,
                  onPlayMedia: (streamUrl) =>
                      _playbackRouter.playDetectedMedia(streamUrl, widget.item.title),
                  ruleTitle: widget.rule.title,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRemainingFlowGrid(BuildContext context) {
    final remainingItems = EpisodeCluster.filterDetailRemainingItems(
      _ruleLoader.detailItems,
      _ruleLoader.clusteredEpisodes,
    );
    if (remainingItems.isEmpty) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (lbCtx, constraints) => StaggeredGrid.count(
        crossAxisCount: ColTypeResolver.gridCrossAxisCount,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        children: ColTypeResolver.buildFlowTiles(
          context: context,
          items: remainingItems,
          availableWidth: constraints.maxWidth,
          onItemTap: _dispatchFlowItemClick,
          onPlayMedia: (streamUrl) =>
              _playbackRouter.playDetectedMedia(streamUrl, widget.item.title),
          ruleTitle: widget.rule.title,
        ),
      ),
    );
  }
}
