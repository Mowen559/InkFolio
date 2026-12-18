import '../../components/tv_focus_navigation.dart';
import '../../../core/device/tv_remote_key_mapper.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../components/hiker_rich_text.dart';
import '../../components/tv_focusable_card.dart';
import 'player_episode_drawer_widgets.dart';
import 'player_live_channel_list.dart';
export 'player_live_channel_queue_helper.dart';

/// 播放器剧集选集抽屉与批量离线缓存组件（封闭 FocusScope + 当前集自动获焦，全兼容 TV 遥控器）
class PlayerEpisodeDrawer extends StatefulWidget {
  final double screenWidth;
  final List<dynamic> episodes;
  final int currentEpIndex;
  final int episodePageSize;
  final int episodeRangeIndex;
  final bool isEpisodesReversed;
  final bool isBatchDownloadMode;
  final bool isLiveChannelQueue;
  final Set<int> selectedDownloadIndices;
  final Map<String, String> downloadStatusMap;
  final bool isEnqueueingBatch;
  final int currentBackupIndex;
  final ValueChanged<int> onSelectEpisode;
  final ValueChanged<int> onRangeIndexChanged;
  final VoidCallback onToggleReversed;
  final VoidCallback onEnterBatchDownloadMode;
  final VoidCallback onExitBatchDownloadMode;
  final VoidCallback onToggleSelectAll;
  final ValueChanged<int> onToggleDownloadItem;
  final VoidCallback onStartBatchDownload;
  final void Function(int lineIndex, String lineName, String lineUrl)? onSwitchBackupLine;
  final VoidCallback onClose;

  const PlayerEpisodeDrawer({
    super.key,
    required this.screenWidth,
    required this.episodes,
    required this.currentEpIndex,
    required this.episodePageSize,
    required this.episodeRangeIndex,
    required this.isEpisodesReversed,
    required this.isBatchDownloadMode,
    this.isLiveChannelQueue = false,
    required this.selectedDownloadIndices,
    required this.downloadStatusMap,
    required this.isEnqueueingBatch,
    this.currentBackupIndex = 0,
    required this.onSelectEpisode,
    required this.onRangeIndexChanged,
    required this.onToggleReversed,
    required this.onEnterBatchDownloadMode,
    required this.onExitBatchDownloadMode,
    required this.onToggleSelectAll,
    required this.onToggleDownloadItem,
    required this.onStartBatchDownload,
    this.onSwitchBackupLine,
    required this.onClose,
  });

  static String cleanEpTitle(dynamic ep, int index) {
    if (ep is Map) {
      final raw = ep['title']?.toString() ?? '第${index + 1}集';
      final clean = HikerRichText.getPlainText(raw).trim();
      return clean.isNotEmpty ? clean : '第${index + 1}集';
    }
    return HikerRichText.getPlainText(ep.toString()).trim();
  }

  static int rangeIndexForEpisode(int index, int total, bool reversed, int pageSize) {
    if (total <= pageSize || pageSize <= 0) return 0;
    final realIndex = reversed ? (total - 1 - index) : index;
    return (realIndex ~/ pageSize).clamp(0, (total - 1) ~/ pageSize);
  }

  @override
  State<PlayerEpisodeDrawer> createState() => _PlayerEpisodeDrawerState();
}

class _PlayerEpisodeDrawerState extends State<PlayerEpisodeDrawer> {
  final FocusScopeNode _drawerFocusScope = FocusScopeNode(debugLabel: 'episodeDrawerScope');
  final FocusNode _activeEpFocusNode = FocusNode(debugLabel: 'drawerActiveEpisode');
  final FocusNode _firstVisibleEpFocusNode = FocusNode(debugLabel: 'drawerFirstEpisode');

  @override
  void initState() {
    super.initState();
    _scheduleInitialFocus();
  }

  @override
  void didUpdateWidget(covariant PlayerEpisodeDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isBatchDownloadMode != widget.isBatchDownloadMode || (!_drawerFocusScope.hasFocus && !_activeEpFocusNode.hasPrimaryFocus)) {
      _scheduleInitialFocus();
    }
  }

  void _scheduleInitialFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_activeEpFocusNode.canRequestFocus) {
        _activeEpFocusNode.requestFocus();
      } else if (_firstVisibleEpFocusNode.canRequestFocus) {
        _firstVisibleEpFocusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _drawerFocusScope.dispose();
    _activeEpFocusNode.dispose();
    _firstVisibleEpFocusNode.dispose();
    super.dispose();
  }

  KeyEventResult _handleDrawerKey(FocusNode node, KeyEvent event) {
    if (event is KeyRepeatEvent && TvRemoteKeyMapper.isBackKey(event.logicalKey)) return KeyEventResult.handled;
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    if (TvRemoteKeyMapper.isBackKey(k)) {
      widget.onClose();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.episodes.length;
    final rangeCount = total <= widget.episodePageSize ? 1 : ((total - 1) ~/ widget.episodePageSize) + 1;
    final safeRange = widget.episodeRangeIndex.clamp(0, rangeCount - 1);
    final startOffset = safeRange * widget.episodePageSize;
    final endOffset = (startOffset + widget.episodePageSize).clamp(0, total);
    final activeRange = PlayerEpisodeDrawer.rangeIndexForEpisode(
      widget.currentEpIndex,
      total,
      widget.isEpisodesReversed,
      widget.episodePageSize,
    );
    final panelWidth = widget.screenWidth > 600 ? 392.0 : (widget.screenWidth < 400 ? widget.screenWidth * 0.90 : widget.screenWidth * 0.82);

    return Positioned.fill(
      child: FocusScope(
        node: _drawerFocusScope,
        autofocus: true,
        onKeyEvent: _handleDrawerKey,
        child: FocusTraversalGroup(
          policy: TvDirectionalTraversalPolicy(),
          child: Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onClose,
                  child: Container(color: Colors.black54),
                ),
              ),
              SizedBox(
                width: panelWidth,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {},
                  child: Container(
                    color: const Color(0xF510131A),
                    padding: const EdgeInsets.all(16),
                    child: SafeArea(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildHeader(context, total, safeRange, activeRange, rangeCount),
                          if (widget.isBatchDownloadMode) PlayerEpisodeDrawerWidgets.buildBatchNotice(),
                          if (widget.onSwitchBackupLine != null)
                            PlayerEpisodeBackupBar(
                              episodes: widget.episodes,
                              currentEpIndex: widget.currentEpIndex,
                              currentBackupIndex: widget.currentBackupIndex,
                              onSwitchBackupLine: widget.onSwitchBackupLine!,
                            ),
                          if (!widget.isLiveChannelQueue && rangeCount > 1) _buildRangeTabs(total, rangeCount, safeRange),
                          const Divider(color: Colors.white24),
                          Expanded(
                            child: widget.isLiveChannelQueue
                                ? PlayerLiveChannelList(
                                    episodes: widget.episodes,
                                    currentEpIndex: widget.currentEpIndex,
                                    activeFocusNode: _activeEpFocusNode,
                                    firstFocusNode: _firstVisibleEpFocusNode,
                                    onSelectEpisode: widget.onSelectEpisode,
                                  )
                                : GridView.builder(
                                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: widget.screenWidth < 450 ? 2 : 3,
                                      mainAxisSpacing: 8,
                                      crossAxisSpacing: 8,
                                      childAspectRatio: widget.screenWidth < 450 ? 2.5 : 2.1,
                                    ),
                                    itemCount: endOffset - startOffset,
                                    itemBuilder: (_, localIdx) {
                                      final displayIdx = startOffset + localIdx;
                                      final realIdx = widget.isEpisodesReversed ? (total - 1 - displayIdx) : displayIdx;
                                      final ep = widget.episodes[realIdx];
                                      final title = PlayerEpisodeDrawer.cleanEpTitle(ep, realIdx);
                                      final rawTitle = (ep is Map ? ep['title']?.toString() : null) ?? title;
                                      final isPlaying = realIdx == widget.currentEpIndex;
                                      final focusNode = isPlaying ? _activeEpFocusNode : (localIdx == 0 ? _firstVisibleEpFocusNode : null);
                                      final autoFocus = isPlaying || focusNode == _firstVisibleEpFocusNode;

                                      return widget.isBatchDownloadMode
                                          ? PlayerEpisodeDrawerWidgets.buildBatchItem(
                                              context,
                                              realIdx: realIdx,
                                              title: title,
                                              rawTitle: rawTitle,
                                              isPlaying: isPlaying,
                                              isSelected: widget.selectedDownloadIndices.contains(realIdx),
                                              downloadStatus: widget.downloadStatusMap[rawTitle] ?? widget.downloadStatusMap[title],
                                              autoFocus: autoFocus,
                                              focusNode: focusNode,
                                              onTap: () => widget.onToggleDownloadItem(realIdx),
                                            )
                                          : PlayerEpisodeDrawerWidgets.buildStandardItem(
                                              context,
                                              realIdx: realIdx,
                                              title: title,
                                              isPlaying: isPlaying,
                                              autoFocus: autoFocus,
                                              focusNode: focusNode,
                                              onTap: () => widget.onSelectEpisode(realIdx),
                                            );
                                    },
                                  ),
                          ),
                          if (widget.isBatchDownloadMode)
                            PlayerEpisodeBatchBottomBar(
                              selectedCount: widget.selectedDownloadIndices.length,
                              total: total,
                              isEnqueueingBatch: widget.isEnqueueingBatch,
                              onStartBatchDownload: widget.onStartBatchDownload,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeaderIcon({
    required Key? key,
    required IconData icon,
    required Color color,
    required double size,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: TvFocusable(
        key: key,
        borderRadius: BorderRadius.circular(18),
        scaleMultiplier: 1.08,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, color: color, size: size),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, int total, int safeRange, int activeRange, int rangeCount) {
    final primary = Theme.of(context).colorScheme.primary;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.isLiveChannelQueue ? '频道列表 (共 $total 台)' : (widget.isBatchDownloadMode ? '选择离线下载集数' : '剧集选集 (共 $total 集)'),
                style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 2),
              Text(
                widget.isBatchDownloadMode
                    ? '已选 ${widget.selectedDownloadIndices.length} / $total 集 · 离线脱机永不过期'
                    : '正在播放: ${PlayerEpisodeDrawer.cleanEpTitle(widget.episodes[widget.currentEpIndex], widget.currentEpIndex)}',
                style: TextStyle(color: widget.isBatchDownloadMode ? Colors.amberAccent : primary, fontSize: 11.5),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        if (widget.isLiveChannelQueue)
          _buildHeaderIcon(
            key: const ValueKey('drawer-close-btn'),
            icon: Icons.close,
            color: Colors.white70,
            size: 22,
            tooltip: '关闭频道列表',
            onTap: widget.onClose,
          )
        else if (!widget.isBatchDownloadMode) ...[
          if (rangeCount > 1 && safeRange != activeRange)
            TvFocusable(
              borderRadius: BorderRadius.circular(8),
              scaleMultiplier: 1.05,
              onTap: () => widget.onRangeIndexChanged(activeRange),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                child: Text('定位当前', style: TextStyle(color: primary, fontSize: 12, fontWeight: FontWeight.w600)),
              ),
            ),
          _buildHeaderIcon(
            key: const ValueKey('drawer-toggle-order'),
            icon: widget.isEpisodesReversed ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
            color: Colors.white70,
            size: 19,
            tooltip: widget.isEpisodesReversed ? '切换为正序' : '切换为倒序',
            onTap: widget.onToggleReversed,
          ),
          _buildHeaderIcon(
            key: const ValueKey('drawer-enter-batch'),
            icon: Icons.download_for_offline_rounded,
            color: Colors.white,
            size: 21,
            tooltip: '批量选择离线下载',
            onTap: widget.onEnterBatchDownloadMode,
          ),
          _buildHeaderIcon(
            key: const ValueKey('drawer-close-btn'),
            icon: Icons.close,
            color: Colors.white70,
            size: 22,
            tooltip: '关闭选集',
            onTap: widget.onClose,
          ),
        ] else ...[
          TvFocusable(
            borderRadius: BorderRadius.circular(8),
            scaleMultiplier: 1.05,
            onTap: widget.onToggleSelectAll,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              child: Text(
                widget.selectedDownloadIndices.length == total ? '取消全选' : '全选',
                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
              ),
            ),
          ),
          _buildHeaderIcon(
            key: const ValueKey('drawer-exit-batch'),
            icon: Icons.close,
            color: Colors.white70,
            size: 22,
            tooltip: '退出多选',
            onTap: widget.onExitBatchDownloadMode,
          ),
        ],
      ],
    );
  }

  Widget _buildRangeTabs(int total, int rangeCount, int safeRange) {
    final primary = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: SizedBox(
        height: 36,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (int rIdx = 0; rIdx < rangeCount; rIdx++) ...[
                if (rIdx > 0) const SizedBox(width: 6),
                Builder(builder: (_) {
                  final s = rIdx * widget.episodePageSize;
                  final e = (s + widget.episodePageSize).clamp(0, total);
                  final label = widget.isEpisodesReversed ? '${total - s}-${total - e + 1}' : '${s + 1}-$e';
                  final isSelected = rIdx == safeRange;
                  return TvFocusable(
                    onTap: () => widget.onRangeIndexChanged(rIdx),
                    borderRadius: BorderRadius.circular(16),
                    scaleMultiplier: 1.04,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: isSelected ? primary.withOpacity(0.26) : Colors.white.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: isSelected ? primary : Colors.white24),
                      ),
                      child: Text(
                        label,
                        style: TextStyle(fontSize: 11, color: isSelected ? Colors.white : Colors.white70, fontWeight: FontWeight.w600),
                      ),
                    ),
                  );
                }),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
