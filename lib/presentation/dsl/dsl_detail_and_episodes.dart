import 'package:flutter/material.dart';
import '../../core/device/deep_breakpoints.dart';
import '../../core/device/device_profile.dart';
import '../../core/history/history_episode_matcher.dart';
import '../../core/toolkits/netdisk_account_store.dart';
import '../../core/toolkits/netdisk_tvbox_extend_helper.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_atomic_and_cards.dart';
import 'dsl_detail_credits_and_reviews.dart';
import 'dsl_detail_resume_helper.dart';
import 'dsl_editorial_theme_scope.dart';
import 'dsl_episode_tile.dart';

export 'dsl_detail_hero_header.dart';

/// 精致石板质感选集矩阵卡片（原生收敛模式下自动合并同类线路并支持一键切回全部原线、TV 首集自动获焦与正/倒序切换）
class DslEpisodeMatrixCard extends StatefulWidget {
  final DeepNodeDefinition node;
  final List<Map<String, dynamic>> playlists;
  final List<Map<String, dynamic>> rawPlaylists;
  final bool hideSourceTabs;
  final bool isLoading;
  final String? resumeEpisodeTitle;
  final bool isPlayingActive;
  final DslActionCallback onTrigger;

  const DslEpisodeMatrixCard({
    super.key,
    required this.node,
    required this.playlists,
    this.rawPlaylists = const [],
    this.hideSourceTabs = false,
    this.isLoading = false,
    this.resumeEpisodeTitle,
    this.isPlayingActive = false,
    required this.onTrigger,
  });

  /// 清洗单集名称（去文件扩展名与网盘分享冗余前缀）并剥离多集重复片名前缀
  static List<String> stripSharedEpisodePrefix(List<String> names) =>
      DslDetailResumeHelper.stripSharedEpisodePrefix(names);

  @override
  State<DslEpisodeMatrixCard> createState() => _DslEpisodeMatrixCardState();
}

class _DslEpisodeMatrixCardState extends State<DslEpisodeMatrixCard> {
  static const int _pageSize = 30;
  int _lineIdx = 0;
  int _chunkIdx = 0;
  bool _reversed = false;
  bool _showRawLines = false;
  bool? _stillCardMode;
  bool _didSyncResumeTarget = false;

  @override
  void initState() {
    super.initState();
    _syncResumeTarget();
  }

  @override
  void didUpdateWidget(covariant DslEpisodeMatrixCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resumeEpisodeTitle != widget.resumeEpisodeTitle) {
      _syncResumeTarget(force: true);
    } else if (!_didSyncResumeTarget && widget.playlists.isNotEmpty) {
      _syncResumeTarget();
    }
  }

  void _syncResumeTarget({bool force = false}) {
    if (!force && _didSyncResumeTarget) return;
    final target = (widget.resumeEpisodeTitle ?? '').trim();
    final src = (_showRawLines && widget.rawPlaylists.isNotEmpty) ? widget.rawPlaylists : widget.playlists;
    if (target.isEmpty || src.isEmpty) return;
    final hit = DslDetailResumeHelper.locateEpisodeInPlaylists(playlists: src, episodeTitle: target, pageSize: _pageSize);
    if (hit == null) return;
    _lineIdx = hit.lineIndex;
    _chunkIdx = hit.chunkIndex;
    _reversed = false;
    _didSyncResumeTarget = true;
  }

  bool _isEpSelected(String title) {
    final target = (widget.resumeEpisodeTitle ?? '').trim();
    return target.isNotEmpty && HistoryEpisodeMatcher.isSameEpisode(title, target);
  }

  Widget _buildPillAction({
    required ThemeData theme,
    required bool isDark,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    final accent = theme.colorScheme.primary;
    return TvFocusable(
      scaleMultiplier: 1.04,
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: (active || focused)
              ? accent.withOpacity(isDark ? 0.22 : 0.12)
              : (isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.04)),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: (active || focused)
                ? accent.withOpacity(0.55)
                : (isDark ? Colors.white.withOpacity(0.10) : Colors.black.withOpacity(0.06)),
            width: 0.85,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13.5, color: accent),
            const SizedBox(width: 4),
            Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: accent)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);
    final accent = theme.colorScheme.primary;
    final hasRawLines = widget.rawPlaylists.length > 1;
    final activePlaylists = (_showRawLines && hasRawLines) ? widget.rawPlaylists : widget.playlists;

    if (activePlaylists.isEmpty) {
      if (widget.isLoading) {
        return DslGlassSurface(
          borderRadius: BorderRadius.circular(20),
          padding: const EdgeInsets.all(22),
          child: Row(
            children: [
              SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: accent)),
              const SizedBox(width: 10),
              Text('正在加载剧集...', style: TextStyle(fontSize: 13, color: theme.hintColor)),
            ],
          ),
        );
      }
      return DslGlassSurface(
        borderRadius: BorderRadius.circular(20),
        padding: const EdgeInsets.all(22),
        child: Row(
          children: [
            Icon(Icons.playlist_remove_rounded, size: 18, color: theme.hintColor),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '暂未扫描到可播放剧集，请检查网盘登录状态或点击上方「目录浏览」查看分享目录',
                style: TextStyle(fontSize: 13, color: theme.hintColor),
              ),
            ),
          ],
        ),
      );
    }

    final safeIdx = _lineIdx.clamp(0, activePlaylists.length - 1);
    final activeLine = activePlaylists[safeIdx];
    final rawEps = (activeLine['episodes'] is List)
        ? (activeLine['episodes'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const <Map<String, dynamic>>[];
    final orderedEps = _reversed ? rawEps.reversed.toList() : rawEps;
    final totalChunks = orderedEps.length > _pageSize ? (orderedEps.length / _pageSize).ceil() : 1;
    final safeChunk = _chunkIdx.clamp(0, totalChunks - 1);
    final episodes = totalChunks > 1
        ? orderedEps.skip(safeChunk * _pageSize).take(_pageSize).toList()
        : orderedEps;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite ? constraints.maxWidth : MediaQuery.sizeOf(context).width;
        final isCompactPhone = width < 480;
        final crossCount = DeepBreakpoints.resolveGridColumns(
          availableWidth: width,
          columns: const {'mobile': 3, 'desktop': 4, 'tv': 6},
          isTv: DeviceProfile.isTv(context),
          isPhone: DeviceProfile.isPhone(context),
        );
        final showLineTabs = activePlaylists.length > 1 && !widget.hideSourceTabs && activeLine['unified'] != true;
        final hasNativeStill = rawEps.any(
          (e) => e['stillFromTmdb'] != true && '${e['still'] ?? e['thumb'] ?? e['pic'] ?? e['cover'] ?? ''}'.trim().isNotEmpty,
        );
        final useStillCards = _stillCardMode ?? hasNativeStill;
        final rawEpNames = [
          for (var idx = 0; idx < episodes.length; idx++)
            (episodes[idx]['name'] ?? '第 ${safeChunk * _pageSize + idx + 1} 集').toString().trim(),
        ];
        final cleanedEpNames = DslEpisodeMatrixCard.stripSharedEpisodePrefix(rawEpNames);

        return Padding(
      padding: EdgeInsets.only(top: isCompactPhone ? 2 : 6, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [accent, accent.withOpacity(0.72)]),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.playlist_play_rounded, size: 17, color: Colors.white),
                  ),
                  const SizedBox(width: 8),
                  Text('选集', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: theme.colorScheme.onSurface)),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: accent.withOpacity(isDark ? 0.18 : 0.10),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      hasRawLines ? '${widget.rawPlaylists.length}线 · ${rawEps.length}集' : '共 ${rawEps.length} 集',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: accent),
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hasRawLines) ...[
                    _buildPillAction(
                      theme: theme,
                      isDark: isDark,
                      icon: Icons.alt_route_rounded,
                      label: _showRawLines ? '收敛' : '${widget.rawPlaylists.length} 线',
                      active: _showRawLines,
                      onTap: () => setState(() {
                        _showRawLines = !_showRawLines;
                        _lineIdx = 0;
                        _chunkIdx = 0;
                      }),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (rawEps.length > 1) ...[
                    _buildPillAction(
                      theme: theme,
                      isDark: isDark,
                      icon: useStillCards ? Icons.grid_view_rounded : Icons.view_carousel_rounded,
                      label: useStillCards ? '宫格' : '剧照',
                      active: useStillCards,
                      onTap: () => setState(() => _stillCardMode = !useStillCards),
                    ),
                    const SizedBox(width: 6),
                    _buildPillAction(
                      theme: theme,
                      isDark: isDark,
                      icon: _reversed ? Icons.south_rounded : Icons.north_rounded,
                      label: _reversed ? '倒序' : '正序',
                      active: _reversed,
                      onTap: () => setState(() {
                        _reversed = !_reversed;
                        _chunkIdx = 0;
                      }),
                    ),
                  ],
                ],
              ),
            ],
          ),
          if (showLineTabs) ...[
            const SizedBox(height: 14),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < activePlaylists.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: TvFocusable(
                        scaleMultiplier: 1.04,
                        borderRadius: BorderRadius.circular(999),
                        onTap: () => setState(() {
                          _lineIdx = i;
                          _chunkIdx = 0;
                        }),
                        builder: (_, isFocused) {
                          final active = i == safeIdx;
                          return AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                            decoration: BoxDecoration(
                              gradient: active ? LinearGradient(colors: [accent, accent.withOpacity(0.82)]) : null,
                              color: active
                                  ? null
                                  : (isFocused
                                      ? accent.withOpacity(0.14)
                                      : (isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.04))),
                              borderRadius: BorderRadius.circular(999),
                              border: active
                                  ? null
                                  : Border.all(
                                      color: isDark ? Colors.white.withOpacity(0.10) : Colors.black.withOpacity(0.06),
                                      width: 0.8,
                                    ),
                              boxShadow: active
                                  ? [BoxShadow(color: accent.withOpacity(0.30), blurRadius: 10, offset: const Offset(0, 3))]
                                  : null,
                            ),
                            child: Text(
                              () {
                                final baseLabel = (activePlaylists[i]['sourceName'] ?? activePlaylists[i]['name'] ?? '线路 ${i + 1}').toString();
                                final inferredProv = NetdiskAccountStore.hasLoadedMemoryCache
                                    ? NetdiskTvboxExtendHelper.inferPlaylistProvider(activePlaylists[i])
                                    : null;
                                return NetdiskTvboxExtendHelper.isExplicitlyUnauthenticatedProvider(inferredProv)
                                    ? '$baseLabel · 未登录'
                                    : baseLabel;
                              }(),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                                color: active ? Colors.white : theme.colorScheme.onSurface.withOpacity(0.82),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (totalChunks > 1) ...[
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var c = 0; c < totalChunks; c++)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: TvFocusable(
                        scaleMultiplier: 1.03,
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => setState(() => _chunkIdx = c),
                        builder: (_, focused) {
                          final active = c == safeChunk;
                          final start = c * _pageSize + 1;
                          final end = ((c + 1) * _pageSize).clamp(1, orderedEps.length);
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                            decoration: BoxDecoration(
                              color: active
                                  ? accent.withOpacity(isDark ? 0.24 : 0.12)
                                  : (focused ? accent.withOpacity(0.10) : Colors.transparent),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: active
                                    ? accent.withOpacity(0.55)
                                    : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
                              ),
                            ),
                            child: Text(
                              '$start-$end',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                                color: active ? accent : theme.hintColor,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          if (useStillCards) ...[
            Builder(
              builder: (ctx) {
                final scope = DslDetailContextScope.maybeOf(ctx);
                final fbBackdrop = scope?.backdrop ?? '';
                final fbCover = scope?.cover ?? '';
                final fbReferer = scope?.referer ?? '';
                final fbUrl = fbBackdrop.isNotEmpty ? fbBackdrop : fbCover;
                final isPosterFb = fbBackdrop.isEmpty && fbCover.isNotEmpty;
                return SizedBox(
                  height: 174,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: episodes.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 12),
                    itemBuilder: (_, idx) {
                      final ep = episodes[idx];
                      final globalIdx = safeChunk * _pageSize + idx;
                      final realIdx = _reversed ? (rawEps.length - 1 - globalIdx) : globalIdx;
                      final img = '${ep['still'] ?? ep['thumb'] ?? ep['pic'] ?? ep['cover'] ?? ''}'.trim();
                      final sub = '${ep['subtitle'] ?? ep['overview'] ?? ep['runtime'] ?? ep['tmdbName'] ?? ''}'.trim();
                      final isSel = _isEpSelected(rawEpNames[idx]);
                      return DslEpisodeStillCard(
                        title: cleanedEpNames[idx],
                        subtitle: sub,
                        imageUrl: img,
                        fallbackImageUrl: fbUrl,
                        isPosterFallback: isPosterFb,
                        referer: fbReferer,
                        selected: isSel,
                        autoFocus: isTv && (isSel || ((widget.resumeEpisodeTitle ?? '').trim().isEmpty && idx == 0)),
                        onTap: () => widget.onTrigger(widget.node.onClick, item: ep, index: realIdx),
                      );
                    },
                  ),
                );
              },
            ),
          ] else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: episodes.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: crossCount,
                mainAxisSpacing: isCompactPhone ? 8 : 10,
                crossAxisSpacing: isCompactPhone ? 8 : 10,
                mainAxisExtent: 52,
              ),
              itemBuilder: (_, idx) {
                final ep = episodes[idx];
                final globalIdx = safeChunk * _pageSize + idx;
                final realIdx = _reversed ? (rawEps.length - 1 - globalIdx) : globalIdx;
                final isSel = _isEpSelected(rawEpNames[idx]);
                return DslEpisodeTile(
                  label: cleanedEpNames[idx],
                  tooltip: rawEpNames[idx],
                  selected: isSel,
                  isPlaying: isSel && widget.isPlayingActive,
                  autoFocus: isTv && (isSel || ((widget.resumeEpisodeTitle ?? '').trim().isEmpty && idx == 0)),
                  onTap: () => widget.onTrigger(widget.node.onClick, item: ep, index: realIdx),
                );
              },
            ),
        ],
      ),
    );
      },
    );
  }
}
