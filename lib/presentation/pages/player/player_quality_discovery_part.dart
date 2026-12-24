part of '../player_page.dart';

extension _PlayerQualityDiscoveryPart on _PlayerPageState {
  Future<void> _postOpenAnalyzeAndEnrich(
      String url, Completer<void> request) async {
    final active = _currentTrack;
    final epoch = _qualitySwitchEpoch;
    bool stillActive() =>
        _isCurrentEpisode(request) &&
        epoch == _qualitySwitchEpoch &&
        (active == null ||
            PlayerTrackQualityEnricher.isSameTrackUrl(active, _currentTrack));
    if (!VideoFastLoaderService.hasSensitiveAuthToken(url) &&
        !url.contains('/download-live/') &&
        M3u8QualityService.instance.isM3u8(url)) {
      final variants = await M3u8QualityService.instance
          .fetchAndAnalyze(url, headers: _currentHeaders);
      if (!stillActive()) return;
      if (variants.isNotEmpty) {
        _masterPlaylistUrls.add(url);
        if (_currentTrack != null && _currentTrack!.url.isNotEmpty) {
          _masterPlaylistUrls.add(_currentTrack!.url);
        }
        _nativeQualityUrls.addAll(variants.map((variant) => variant.url));
        final pref = PlayerQualityMemory.instance.getCachedPreferredQuality(
            ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl);
        final merged = PlayerTrackQualityEnricher.mergeAnalyzedMasterTracks(
          existingTracks: _m3u8Tracks,
          sourceTrack: _currentTrack ??
              M3u8Track(
                  label: '自动画质',
                  url: url,
                  bandwidth: 0,
                  headers: _currentHeaders),
          analyzedSubTracks: variants,
          fallbackHeaders: _currentHeaders,
          preferredQuality: pref,
        );
        _mutateState(() {
          _m3u8Tracks = merged.tracks;
          _currentTrack = merged.active;
        });
        _rememberCurrentEpisodeTracks();
        bool mayApplyPreference() =>
            stillActive() &&
            !_hasRenderedFirstFrame &&
            !_player.state.playing &&
            !_manualQualityLocked &&
            !_stallDowngradedThisEpisode;
        if (pref != null &&
            pref.isNotEmpty &&
            mayApplyPreference() &&
            !PlayerTrackQualityEnricher.isSameTrackUrl(
                merged.preferred, merged.active)) {
          await _openAlternateTrack(merged.preferred, request,
              stillNeeded: mayApplyPreference);
        }
      }
    }
    if (_m3u8Tracks.length <= 1) return;
    await Future.delayed(const Duration(milliseconds: 1400));
    if (_isCurrentEpisode(request)) {
      await _enrichRemainingTracksInBackground(request);
    }
  }

  Future<void> _enrichRemainingTracksInBackground(
      Completer<void> request) async {
    final prefQ = PlayerQualityMemory.instance.getCachedPreferredQuality(
        ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl);
    final active = _currentTrack;
    final epoch = _qualitySwitchEpoch;
    final outcome = await PlayerTrackController.discoverAndPickUpgrade(
      currentTracks: _m3u8Tracks,
      activeTrack: _currentTrack,
      failedTrackUrls: _failedTrackUrls,
      preferredQuality: prefQ,
      manualQualityLocked: _manualQualityLocked || _stallDowngradedThisEpisode,
      resolveTrack: (t) => _resolveTrack(t, request),
      isCancelled: () => !_isCurrentEpisode(request),
    );
    if (outcome == null ||
        !_isCurrentEpisode(request) ||
        epoch != _qualitySwitchEpoch ||
        !PlayerTrackQualityEnricher.isSameTrackUrl(active, _currentTrack)) {
      return;
    }
    _mutateState(() => _m3u8Tracks = outcome.tracks);
    _rememberCurrentEpisodeTracks();
  }
}
