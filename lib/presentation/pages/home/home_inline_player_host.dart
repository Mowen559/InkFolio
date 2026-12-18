import 'package:flutter/material.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/player/multi_line_aggregator.dart';
import '../../../core/player/multi_line_tab_extractor.dart';
import '../../../core/router/action/page_title_resolver.dart';
import '../../../core/router/hiker_action_parser.dart';
import '../../../core/router/hiker_page_flags.dart';
import '../../../core/rules/comic_media_detector.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/page_frame.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/col_types/poster_url_extractor.dart';
import '../../components/hiker_image.dart';
import '../../components/hiker_rich_text.dart';
import '../player/docked_cinema_poster_stage.dart';
import '../player/docked_player_stage.dart';
import '../player/inline_player_bridge.dart';
import '../../components/col_types/media_webview_tile.dart';
import '../player_page.dart';

/// 主页详情栈帧内嵌顶部/左栏影院剧场宿主容器 (支持首帧预览平滑淡入播放与宽屏左右分栏)
class HomeInlinePlayerHost extends StatelessWidget {
  final InlinePlaybackRequest? request;
  final InlinePlayerBridge bridge;
  final String? coverUrl;
  final String title;
  final int episodeCount;
  final bool isLoading;
  final String statusHint;
  final VoidCallback onBack;
  final VoidCallback? onPlayPreview;
  final VoidCallback onClose;
  final ValueChanged<int> onEpisodeChanged;
  final Widget child;

  const HomeInlinePlayerHost({
    super.key,
    required this.request,
    required this.bridge,
    this.coverUrl,
    this.title = '',
    this.episodeCount = 0,
    this.isLoading = false,
    this.statusHint = '正在加载详情内容与选集...',
    required this.onBack,
    this.onPlayPreview,
    required this.onClose,
    required this.onEpisodeChanged,
    required this.child,
  });

  /// 解析独立占满视口的内嵌 WebView 条目（委托 [MediaWebviewTile] 统一过滤空白分割符与 0 高度占位）
  static RuleItem? resolveStandaloneWebviewItem(
    List<RuleItem> displayItems, {
    bool isImmersiveSubpage = false,
  }) =>
      MediaWebviewTile.resolveStandaloneWebviewItem(
        displayItems,
        isImmersiveSubpage: isImmersiveSubpage,
      );

  /// 判断栈帧是否为纯独立全屏 WebView 容器（不含常规选集流）
  static bool isFullscreenWebviewFrame(PageFrame? frame, List<RuleItem> items) {
    if (frame == null) return false;
    return resolveStandaloneWebviewItem(items) != null;
  }

  /// 判断栈帧是否应启用沉浸式隐藏底栏/搜索栏样式（如 `#immersiveTheme#`）
  static bool isImmersiveFrame(PageFrame? frame, {required bool canPopStack}) {
    if (!canPopStack || frame == null) return false;
    return frame.targetUrl.contains('#immersiveTheme#') ||
        (frame.subpagePath ?? '').toLowerCase().contains('player') ||
        isFullscreenWebviewFrame(frame, frame.items);
  }

  static final RegExp _detailSubpagePathRegex = RegExp(
    r'^(?:erji|detail|detailpage|voddetail|xiangqing|vod|play|video|movie|bangumi|fanju|juji|ep|ej|二级|详情|选集|播放)$',
    caseSensitive: false,
  );

  static bool _isPosterBannerX5Item(RuleItem it) {
    final rawUrl = (it.url ?? '').trim();
    final decoded = PosterUrlExtractor.safeDecodePercent(rawUrl);
    return decoded.contains('二级X5样式') ||
        rawUrl.contains('%E4%BA%8C%E7%BA%A7X5%E6%A0%B7%E5%BC%8F') ||
        decoded.contains('haibao') ||
        decoded.contains('header.html') ||
        decoded.contains('dzHouse') ||
        decoded.contains('weisyr') ||
        it.extra['id'] == 'detailid' ||
        it.extra['id'] == 'x5新样式' ||
        it.extra['isPosterBanner'] == true ||
        (it.desc != null && it.desc!.contains('list&&'));
  }

  static bool _hasEmbeddedRuleX5Player(List<RuleItem> items) {
    return items.any((it) {
      if (it.colType != ArticleColType.x5WebviewSingle) return false;
      final rawDesc = (it.desc ?? '').trim();
      if (rawDesc == '0' || it.extra['height'] == '0' || it.extra['height'] == 0) return false;
      final rawUrl = (it.url ?? '').trim();
      if (rawUrl.contains('SlideX.html') || it.extra['slides'] is List) return false;
      return !_isPosterBannerX5PlayerOrHeader(it, rawUrl);
    });
  }

  static bool _isPosterBannerX5PlayerOrHeader(RuleItem it, String rawUrl) =>
      _isPosterBannerX5Item(it) && PosterUrlExtractor.extractPosterItemFromWebUrl(it, rawUrl) != null;

  /// 判断当前主页栈帧是否应展现内嵌视频播放窗口（仅聚合模式开启且为影视视频详情时展现，自带 X5 播放器的规则避免双播放器叠压）
  static bool isCinemaDetailFrame({
    required PageFrame? frame,
    required List<RuleItem> items,
    required bool canPopStack,
    required bool isTv,
    required bool hasActiveInlinePlayer,
    bool? aggregationEnabledOverride,
  }) {
    if (isTv || !canPopStack || frame == null) return false;
    if (isFullscreenWebviewFrame(frame, items) || _hasEmbeddedRuleX5Player(items)) return false;
    final aggEnabled = aggregationEnabledOverride ??
        AppSettings.instance.isAggregationEnabledForRule(frame.rule.title);
    if (!aggEnabled ||
        ComicMediaDetector.isNonVideoDetailFrame(
            rule: frame.rule, frame: frame, items: items)) return false;
    if (items.any((it) => it.colType == ArticleColType.input)) {
      final hasEpisodes = (frame.multiLineData?.isValid ?? false) ||
          MultiLineAggregator.countPotentialLines(items, multiLineData: frame.multiLineData) >= 2 ||
          items.where(MultiLineAggregator.isPlayableEpisode).length >= 2;
      if (!hasEpisodes) return false;
    }
    final flags = HikerPageFlags.parse(frame.targetUrl);
    if (flags.readTheme || flags.gameTheme) return false;
    final hasPlayable = (frame.multiLineData?.isValid ?? false) ||
        (!frame.isLoading && hasAnyAutoPlayableEpisodeFast(items));
    final isDetailKind = frame.entry == 'detail' ||
        frame.entry == 'sdetail' ||
        (frame.entry == 'subpage' &&
            (hasPlayable ||
                MultiLineTabExtractor.detectTabLineControls(items).hasTabLines ||
                _detailSubpagePathRegex.hasMatch((frame.subpagePath ?? '').trim())));
    if (!isDetailKind) return false;
    if (hasActiveInlinePlayer) return true;
    if (!frame.isLoading && items.isNotEmpty && !hasPlayable) return false;
    if (frame.isLoading && (frame.entry == 'detail' || frame.entry == 'sdetail')) return true;
    return AppSettings.isLikelyVideoOrAnimeRule(frame.rule) || hasPlayable;
  }

  /// 提取并吸收详情流顶部重复的海报横幅卡片，避免「黑底播放器 + 深色模糊海报卡片」双暗块堆叠
  static ({RuleItem? banner, List<RuleItem> remainingItems}) extractHeroBanner(List<RuleItem> items) {
    for (int i = 0; i < items.length && i < 3; i++) {
      final it = items[i];
      final col = it.colType;
      if (col == ArticleColType.x5WebviewSingle && _isPosterBannerX5Item(it)) {
        final parsedBanner = PosterUrlExtractor.extractPosterItemFromWebUrl(it, it.url ?? '');
        if (parsedBanner != null) {
          final next = List<RuleItem>.from(items)..removeAt(i);
          return (banner: parsedBanner, remainingItems: next);
        }
      }
      if (col == ArticleColType.movie1VerticalPic ||
          col == ArticleColType.movie1VerticalPicBlur ||
          col == ArticleColType.movie1LeftPic ||
          col == ArticleColType.icon1LeftPic) {
        final next = List<RuleItem>.from(items)..removeAt(i);
        return (banner: it, remainingItems: next);
      }
    }
    return (banner: null, remainingItems: items);
  }

  static bool isGenericTitleToken(String? raw) => PageTitleResolver.isGenericSeriesTitle(raw);

  /// 从详情流条目提取显式剧名（如 `剧名:凡人修仙传`）或漫画/影视海报卡片首行标题，规避顶栏副标题干扰弹幕与足迹识别
  static String extractDramaTitleFromItems(List<RuleItem>? items) {
    if (items == null || items.isEmpty) return '';
    final pattern = RegExp(r'(?:^|[\r\n|])\s*(?:剧名|片名|番名|动漫名|漫画名|书名|名称)\s*[:：]\s*([^\r\n|]+)');
    for (final item in items.take(8)) {
      for (final raw in [item.title, item.desc]) {
        if (raw == null || raw.isEmpty) continue;
        final normalized = raw
            .replaceAll(RegExp(r'<br\s*/?>|</(?:p|div|li|tr|h\d)>', caseSensitive: false), '\n')
            .replaceAll(RegExp(r'<[^>]+>'), '')
            .trim();
        final plain = normalized.isNotEmpty ? normalized : HikerRichText.getPlainText(raw).trim();
        if (plain.isEmpty) continue;
        final m = pattern.firstMatch(plain);
        if (m != null) {
          final extracted = (m.group(1) ?? '')
              .split(RegExp(r'\s{2,}|\s*(?:导演|主演|编剧|类型|地区|语言|状态|年份|更新|简介)\s*[:：]'))
              .first
              .trim();
          if (!isGenericTitleToken(extracted)) return extracted;
        }
      }
    }
    for (final item in items.take(4)) {
      final col = item.colType;
      if (col != ArticleColType.movie1VerticalPic &&
          col != ArticleColType.movie1VerticalPicBlur &&
          col != ArticleColType.movie1LeftPic &&
          col != ArticleColType.icon1LeftPic) {
        continue;
      }
      final lines = item.title
          .replaceAll(RegExp(r'<br\s*/?>|</(?:p|div|li|tr|h\d)>', caseSensitive: false), '\n')
          .replaceAll('<>', '')
          .split(RegExp(r'[\r\n]+'))
          .map((e) => HikerRichText.getPlainText(e).replaceAll('<>', '').trim())
          .where((e) => e.isNotEmpty);
      for (final line in lines) {
        if (RegExp(r'^(?:作者|状态|类别|分类|类型|地区|年份|更新|简介|标签|人气|评分)\s*[:：]').hasMatch(line)) {
          continue;
        }
        final clean = line.replaceFirst(RegExp(r'^(?:书名|漫画|名称|标题)\s*[:：]\s*'), '').trim();
        if (!isGenericTitleToken(clean) && !RegExp(r'^(?:hiker|https?):\/\/', caseSensitive: false).hasMatch(clean)) {
          return clean;
        }
      }
    }
    return '';
  }

  /// 优先采用详情内容里的显式剧名，其次回退非泛化帧标题与父条目名
  static String resolveSeriesTitle(PageFrame? frame) {
    final hint = extractDramaTitleFromItems(frame?.items);
    if (hint.isNotEmpty) return hint;
    final pageTitle = HikerRichText.getPlainText(frame?.pageTitle ?? '').trim();
    if (!isGenericTitleToken(pageTitle)) return pageTitle;
    final parentTitle = HikerRichText.getPlainText(frame?.parentItem?.title ?? '').trim();
    if (!isGenericTitleToken(parentTitle)) return parentTitle;
    return '';
  }

  /// 整合栈帧透传参数与封面图地址用于播放器首帧背景衔接
  static Map<String, dynamic>? buildDetailExtra(PageFrame? topFrame, bool isDetailFrame) {
    final rawCover = (topFrame?.parentItem?.img ?? '').trim();
    final dramaHint = extractDramaTitleFromItems(topFrame?.items);
    final hasPageParams = topFrame?.pageParams != null && topFrame!.pageParams!.isNotEmpty;
    final hasItemExtra = topFrame?.parentItem != null && topFrame!.parentItem!.extra.isNotEmpty;
    final baseExtra = (isDetailFrame && (hasPageParams || hasItemExtra))
        ? (hasPageParams ? topFrame.pageParams : topFrame.parentItem!.extra)
        : null;
    if ((rawCover.isNotEmpty && !rawCover.startsWith('hiker://')) || dramaHint.isNotEmpty) {
      return <String, dynamic>{
        ...?baseExtra,
        if (rawCover.isNotEmpty && !rawCover.startsWith('hiker://')) '__coverUrl': rawCover,
        if (dramaHint.isNotEmpty) '__seriesTitleHint': dramaHint,
      };
    }
    return baseExtra;
  }

  /// 按选集下标生成更新后的内嵌播放请求（用于 HomePortalPart 状态同步）
  static InlinePlaybackRequest? switchReqEpisode(InlinePlaybackRequest? req, int idx) {
    final eps = req?.episodes;
    if (req == null || eps == null || idx < 0 || idx >= eps.length) return null;
    final ep = eps[idx];
    return req.copyWithEpisode(
      videoUrl: ep['url'] ?? req.videoUrl,
      sourceUrl: ep['url'] ?? req.sourceUrl,
      title: ep['title'] ?? req.title,
      episodes: eps,
      initialEpisodeIndex: idx,
    );
  }

  static final RegExp _playWebviewUrlRegex = RegExp(
    r'(?:/play/|/play-|/vodplay/|/vod-play/|play\.html|\.m3u8|\.mp4)',
    caseSensitive: false,
  );

  static bool _isDirectAutoPlayableCandidate(RuleItem candidate) {
    final url = (candidate.url ?? '').trim();
    if (url.isEmpty || url == 'hiker://empty') return false;
    if (url.startsWith('hiker://page/') || url.startsWith('hiker://search')) return false;
    if (ComicMediaDetector.isNonVideoEpisodeUrl(url)) return false;
    if (HikerActionParser.parseRuleAction(url) != null) return false;
    final flags = HikerPageFlags.parse(url);
    if (flags.readTheme || flags.gameTheme) return false;
    final script = HikerActionParser.parseScriptAction(url);
    if (script != null && (script.marker == 'lazyRule' || script.marker == 'webLazyRule')) return true;
    if (flags.fullTheme) return false;
    final nav = HikerActionParser.parseNavigation(url);
    return nav.kind == HikerNavKind.video ||
        url.startsWith('x5Rule://') ||
        (nav.kind == HikerNavKind.webview && _playWebviewUrlRegex.hasMatch(url));
  }

  /// O(N) 短路探测：发现首个可起播选集即返回，避免在每次 build() 上触发全量多线聚类的昂贵开销
  static bool hasAnyAutoPlayableEpisodeFast(List<RuleItem> items) {
    for (final it in items) {
      if (MultiLineAggregator.isPlayableEpisode(it) && _isDirectAutoPlayableCandidate(it)) return true;
    }
    return false;
  }

  /// 在帧列表中探测首个可直接内嵌起播的分集与总集数（优先复用已预热缓存，淘汰双轨重复聚类）
  static ({RuleItem item, int count})? findFirstAutoPlayableEpisode(
    List<RuleItem> items, {
    required bool multiLineAggregation,
    List<FusedEpisodeItem>? precomputedFusedEpisodes,
  }) {
    if (items.isEmpty) return null;
    final clustered = (precomputedFusedEpisodes != null && precomputedFusedEpisodes.isNotEmpty)
        ? precomputedFusedEpisodes
        : MultiLineAggregator.aggregateAndCollapseEpisodes(items, enabled: multiLineAggregation);
    for (final ep in clustered) {
      if (_isDirectAutoPlayableCandidate(ep.primaryItem)) return (item: ep.primaryItem, count: clustered.length);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final activeReq = request;
    final showEmbeddedBackChrome = !DeviceProfile.isDesktop(context);
    final cleanReqTitle = activeReq != null ? HikerRichText.getPlainText(activeReq.title).trim() : '';
    final bridgeStatus = activeReq != null
        ? (cleanReqTitle.isNotEmpty ? '正在播放 · $cleanReqTitle' : '正在播放当前剧集')
        : (isLoading ? statusHint : '影院舞台就绪 · 下方选集可一键切换');

    return DockedDetailSplitHost(
      coverUrl: coverUrl,
      statusLabel: bridgeStatus,
      episodeBadge: episodeCount > 0 ? '共 $episodeCount 集' : null,
      isLoading: isLoading && activeReq == null,
      player: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        reverseDuration: Duration.zero,
        transitionBuilder: DockedDetailSplitHost.buildSmoothStageTransition,
        child: activeReq != null
            ? PlayerPage(
                key: ValueKey('home_inline_${activeReq.sessionKey}'),
                videoUrl: activeReq.videoUrl,
                sourceUrl: activeReq.sourceUrl,
                title: activeReq.title,
                seriesTitle: activeReq.seriesTitle,
                ruleTitle: activeReq.ruleTitle,
                detailUrl: activeReq.detailUrl,
                detailInlineRule: activeReq.detailInlineRule,
                detailExtra: activeReq.detailExtra,
                episodes: activeReq.episodes,
                initialEpisodeIndex: activeReq.initialEpisodeIndex,
                initialPosition: activeReq.initialPosition,
                restoredSession: activeReq.restoredSession,
                embeddedMode: true,
                showEmbeddedBack: showEmbeddedBackChrome,
                inlineBridge: bridge,
                onEmbeddedBack: onBack,
                onEmbeddedClose: onClose,
                onEpisodeChanged: onEpisodeChanged,
              )
            : DockedCinemaPosterStage(
                key: const ValueKey('home_cinema_poster_stage'),
                coverUrl: coverUrl,
                title: title,
                episodeCount: episodeCount,
                isLoading: isLoading,
                statusHint: statusHint,
                showBackButton: showEmbeddedBackChrome,
                onBack: onBack,
                onPlay: onPlayPreview,
              ),
      ),
      detail: child,
    );
  }
}

/// 首页详情流吸收大横幅后的主题海报与完整元数据头卡片（保留封面、片名、来源及类型/年份/地区/主演等可见信息）
class HomeDetailCompactHeader extends StatefulWidget {
  final String title;
  final String? ruleTitle;
  final RuleItem? bannerItem;

  const HomeDetailCompactHeader({
    super.key,
    required this.title,
    this.ruleTitle,
    this.bannerItem,
  });

  @override
  State<HomeDetailCompactHeader> createState() => _HomeDetailCompactHeaderState();
}

class _HomeDetailCompactHeaderState extends State<HomeDetailCompactHeader> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rawTitle = (widget.bannerItem?.title.trim().isNotEmpty == true)
        ? widget.bannerItem!.title
        : widget.title;
    final cleanTitle = HikerRichText.getPlainText(rawTitle).trim();
    final desc = (widget.bannerItem?.desc ?? '').trim();
    final posterUrl = (widget.bannerItem?.img ?? '').trim();
    final hasPoster = posterUrl.isNotEmpty && !posterUrl.startsWith('hiker://');
    final sourceTag = (widget.ruleTitle ?? '').trim();
    if (cleanTitle.isEmpty && desc.isEmpty && !hasPoster) {
      return const SizedBox.shrink();
    }

    final isLongDesc = desc.length > 130 || '\n'.allMatches(desc).length >= 5;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withOpacity(0.35),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasPoster) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: HikerImage(
                imageUrl: posterUrl,
                width: 76,
                height: 106,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  cleanTitle.isNotEmpty ? cleanTitle : '视频详情',
                  style: theme.textTheme.titleMedium?.copyWith(fontSize: 16.5, fontWeight: FontWeight.w700, height: 1.25),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (sourceTag.isNotEmpty) _buildSourceBadge(theme, sourceTag),
                if (desc.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  HikerRichText(
                    text: desc,
                    style: TextStyle(fontSize: 12.5, color: theme.colorScheme.onSurfaceVariant, height: 1.45),
                    maxLines: _expanded ? null : 6,
                    overflow: _expanded ? TextOverflow.clip : TextOverflow.ellipsis,
                  ),
                  if (isLongDesc) _buildExpandToggle(theme),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSourceBadge(ThemeData theme, String sourceTag) => Padding(
        padding: const EdgeInsets.only(top: 5),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(color: theme.colorScheme.primaryContainer, borderRadius: BorderRadius.circular(6)),
          child: Text(sourceTag, style: TextStyle(fontSize: 11, color: theme.colorScheme.primary)),
        ),
      );

  Widget _buildExpandToggle(ThemeData theme) => Align(
        alignment: Alignment.centerRight,
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: const EdgeInsets.only(top: 4, left: 6, right: 2, bottom: 2),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(_expanded ? '收起' : '展开全部', style: TextStyle(fontSize: 12, color: theme.colorScheme.primary)),
              Icon(_expanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded, size: 16, color: theme.colorScheme.primary),
            ]),
          ),
        ),
      );
}
