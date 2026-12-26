part of 'comic_reader_page.dart';

extension _ComicReaderPageControls on _ComicReaderPageState {
  Widget _buildComicReaderTopControls(BuildContext context) => Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (_, event) => _handleTopControlKey(event),
            child: _buildComicReaderTopBar(context),
          ),
        ),
      );

  KeyEventResult _handleTopControlKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.ignored;
    }
    final target =
        _topBackFocusNode.hasPrimaryFocus && _prevEpFocusNode.canRequestFocus
            ? _prevEpFocusNode
            : (_nextEpFocusNode.canRequestFocus
                ? _nextEpFocusNode
                : (_prevEpFocusNode.canRequestFocus ? _prevEpFocusNode : null));
    if (target == null) return KeyEventResult.ignored;
    target.requestFocus();
    return KeyEventResult.handled;
  }

  Widget _buildComicReaderTopBar(BuildContext context) => Container(
        color: Colors.black.withOpacity(0.85),
        padding: EdgeInsets.only(
          top: MediaQuery.of(context).padding.top + 4,
          bottom: 8,
          left: 8,
          right: 8,
        ),
        child: Row(
          children: [
            ReaderTvIconButton(
              focusNode: _topBackFocusNode,
              icon: Icons.arrow_back,
              color: Colors.white,
              tooltip: '返回',
              onTap: () => SafeNavigator.safePop(context),
            ),
            const SizedBox(width: 4),
            _buildComicReaderTitle(),
            const KernelSlotBar(
              slotName: 'player.controlBar',
              evalContext: {'mediaType': 'comic'},
              foregroundColor: Colors.white,
              compactIconOnly: true,
            ),
            _buildComicReaderModeButton(),
            ComicReaderFullscreenButton(
              controller: _fullscreenController,
              focusNode: _topFullscreenFocusNode,
            ),
            if (_currentImages.isNotEmpty)
              _buildComicReaderDownloadButton(context),
            ReaderTvIconButton(
              focusNode: _topMenuFocusNode,
              icon: Icons.menu,
              color: Colors.white,
              tooltip: '话数目录',
              onTap: _showEpisodesDrawer,
            ),
          ],
        ),
      );

  Widget _buildComicReaderTitle() => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.comicTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            Text(
              _currentEpisodeTitle,
              style: const TextStyle(fontSize: 11, color: Colors.white60),
            ),
          ],
        ),
      );

  Widget _buildComicReaderModeButton() => ReaderTvIconButton(
        focusNode: _topModeFocusNode,
        icon: _mode == ComicReadingMode.scroll
            ? Icons.view_day_outlined
            : Icons.auto_stories_outlined,
        color: Colors.white,
        tooltip: _mode == ComicReadingMode.scroll ? '切换为横向翻页' : '切换为长卷轴',
        onTap: _toggleComicReadingMode,
      );

  Widget _buildComicReaderDownloadButton(BuildContext context) =>
      ReaderTvIconButton(
        focusNode: _topDownloadFocusNode,
        icon: Icons.download_for_offline_outlined,
        color: Colors.white,
        tooltip: '缓存本话图片',
        onTap: () => ReaderOfflineActions.cacheComicAlbum(
          context,
          comicTitle: widget.comicTitle,
          episodeTitle: _currentEpisodeTitle,
          images: _currentImages,
          rule: widget.rule,
        ),
      );

  Widget _buildComicReaderBottomControls(BuildContext context) => Positioned(
        bottom: 0,
        left: 0,
        right: 0,
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (_, event) => _handleBottomControlKey(event),
            child: _buildComicReaderEpisodeBar(context),
          ),
        ),
      );

  KeyEventResult _handleBottomControlKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    final target = _prevEpFocusNode.hasPrimaryFocus
        ? _topBackFocusNode
        : _topMenuFocusNode;
    if (!target.canRequestFocus) return KeyEventResult.ignored;
    target.requestFocus();
    return KeyEventResult.handled;
  }

  Widget _buildComicReaderEpisodeBar(BuildContext context) => Container(
        color: Colors.black.withOpacity(0.85),
        padding: EdgeInsets.only(
          top: 12,
          bottom: MediaQuery.of(context).padding.bottom + 12,
          left: 20,
          right: 20,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            ReaderTvPillButton(
              focusNode: _prevEpFocusNode,
              label: '上一话',
              icon: Icons.arrow_back_ios,
              foregroundColor: Colors.white,
              borderSide: const BorderSide(color: Colors.white24),
              onTap: _currentIndex > 0
                  ? () => _loadEpisode(_currentIndex - 1)
                  : null,
            ),
            Text(
              '第 ${_currentIndex + 1} / ${widget.episodes.isNotEmpty ? widget.episodes.length : 1} 话',
              style: const TextStyle(fontSize: 13, color: Colors.white70),
            ),
            ReaderTvPillButton(
              focusNode: _nextEpFocusNode,
              label: '下一话',
              icon: Icons.arrow_forward_ios,
              iconTrailing: true,
              foregroundColor: Colors.white,
              backgroundColor: Theme.of(context).colorScheme.primary,
              onTap: _currentIndex < widget.episodes.length - 1
                  ? () => _loadEpisode(_currentIndex + 1)
                  : null,
            ),
          ],
        ),
      );
}
