# player-episode-title-sync Specification

## Purpose
TBD - created by archiving change fix-player-episode-title-sync. Update Purpose after archive.

## Requirements

### Requirement: Player Titles Stay Synchronized During Continuous Episode Switching
The video player UI, loading overlay, MediaSession, DLNA cast metadata, and in-app PiP window SHALL dynamically reflect the current episode's series title and episode label rather than retaining the initial episode title baked into `widget.title`.

#### Scenario: Auto-playing or manually switching from Episode 1 to Episode 2 updates all titles
- **WHEN** `PlayerPage` opens with `title: "凡人修仙传 - 第01集"` and switches (automatically or manually) to Episode 2 (`"第02集"`)
- **THEN** the top bar primary title displays `"凡人修仙传"`, the subtitle displays `"第02集"`, and full display titles (loading stage, MediaSession, DLNA cast, PiP handoff) display `"凡人修仙传 - 第02集"`.

#### Scenario: Separator-delimited numeric initial title strips stale episode number
- **WHEN** `HistoryDisplayFormatter.extractSeriesAndEpisode` receives `rawTitle: "凡人修仙传 - 01"` and current `episodeTitle: "02"`
- **THEN** `seriesTitle` resolves to `"凡人修仙传"` and `episodeTitle` resolves to `"02"`.
