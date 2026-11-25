# Design: Dynamic Player Title Sync Across Continuous Episodes

## 1. Series / Episode Title Separation (`history_display_formatter.dart`)
- `HistoryDisplayFormatter.extractSeriesAndEpisode` already separates `rawTitle` using `explicitSeriesTitle`, `cleanEp`, `cleanInitialEp`, and `_trailingEpisodeRegex`.
- Extend trailing-suffix detection to also recognize separator-delimited numeric suffixes (`r'^(.*?)\s*[-·—]\s*(0*\d{1,4})$'`) when `series` is still derived from `rawTitle`, so `"凡人修仙传 - 01"` reliably yields `seriesTitle = "凡人修仙传"` while titles without separators like `"2012"` remain untouched.

## 2. Dynamic Title Accessors in `_PlayerPageState` (`player_playback_part.dart`)
- `_displaySeriesTitle`: returns `seriesTitle` from `_extractEffectiveSeriesAndEpisode()`.
- `_displayEpisodeSubtitle`: returns `episodeTitle` when non-empty and not identical to `_displaySeriesTitle`.
- `_displayFullTitle`: returns `"$series - $ep"` when subtitle exists, else `series`.

## 3. Consistent Consumers
- `player_overlays_part.dart`:
  - Top bar line 1 uses `_displaySeriesTitle`; line 2 uses `_displayEpisodeSubtitle` (never shows stale Episode 1 suffix).
  - Loading stage uses `_displayFullTitle`.
  - DLNA cast uses `_displayFullTitle`.
- `player_playback_part.dart`:
  - `updateMediaSession` uses `_displayFullTitle`.
  - `_switchEpisode` immediately refreshes `updateMediaSession` and `AgentContextRegistry.instance.updateMetadata('player_active', episodeIndex: index)`.
- `player_drawer_and_sheets_part.dart`:
  - `_enterInAppMiniWindow` passes `title: _displayFullTitle` and `seriesTitle: _displaySeriesTitle`.
- `global_video_pip_overlay.dart`:
  - Renders formatted series + current episode title in the PiP header bar.
