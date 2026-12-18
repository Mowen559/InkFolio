part of '../player_page.dart';

extension _PlayerSeekThumbnailPart on _PlayerPageState {
  Widget _buildSeekThumbnailWorker() {
    final episodes = _episodes;
    final isSeeking = _isUserSeeking ||
        _isScrubbingSlider ||
        (_dragMode == 'horizontal' && _isRealDragging);
    final trackUrl = episodes != null &&
            _currentEpIndex >= 0 &&
            _currentEpIndex < episodes.length
        ? episodes[_currentEpIndex]['thumbnailTrack']
        : null;
    return PlayerSeekThumbnailWorker(
      catalog: _seekThumbnailCatalog,
      source: _resolvedPlayUrl ?? _currentTrack?.url ?? _effectiveVideoUrl,
      trackUrl: trackUrl,
      headers: Map<String, String>.from(_currentHeaders),
      duration: _duration,
      previewPosition:
          isSeeking ? _effectiveDisplayPosition() : _hoverProgressPosition,
      isPreviewActive: isSeeking || _hoverProgressPosition != null,
      hasRenderedFirstFrame: _hasRenderedFirstFrame,
      isBuffering: _isBuffering || _player.state.buffering,
      isLive: _isEffectiveLivePlayback,
    );
  }
}
