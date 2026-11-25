# Change: Fix Stale Title Display During Continuous Episode Playback

## Why
When entering `PlayerPage` from `DetailPage`, `widget.title` is passed with the initial episode baked in (e.g., `"凡人修仙传 - 第01集"`). During continuous playback (auto-next, next/previous buttons, or episode drawer selection):
1. `player_overlays_part.dart` renders static `widget.title` as the top-bar primary title, so after advancing to Episode 2, 3, ..., the top bar still displays `"凡人修仙传 - 第01集"` while the subtitle shows `"第02集"`.
2. `CastControlSheet`, `NativeAgentBridge.updateMediaSession`, `VideoPipSession` (in-app mini-window), `_buildLoadingStage`, and `AgentContextRegistry` also reuse static `widget.title` and do not refresh metadata on `_switchEpisode`.

## What Changes
- Enhance `HistoryDisplayFormatter.extractSeriesAndEpisode` to also cleanly strip separator-prefixed numeric episode suffixes (e.g., `"凡人修仙传 - 01"` -> `"凡人修仙传"`) without touching standalone numeric movie names.
- Add dynamic display-title helpers (`_displaySeriesTitle`, `_displayEpisodeSubtitle`, `_displayFullTitle`) in `player_playback_part.dart` backed by `_extractEffectiveSeriesAndEpisode()`.
- Update `player_overlays_part.dart`, `player_playback_part.dart`, `player_drawer_and_sheets_part.dart`, and `global_video_pip_overlay.dart` so top bar, loading stage, DLNA cast, MediaSession, AgentContextRegistry, and in-app PiP mini-window all stay synchronized with the currently playing episode.

## Impact
- Affected specs: `player-episode-title-sync`
- Affected files: `history_display_formatter.dart`, `player_playback_part.dart`, `player_overlays_part.dart`, `player_drawer_and_sheets_part.dart`, `global_video_pip_overlay.dart`, plus unit tests.
