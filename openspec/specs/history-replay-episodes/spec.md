# history-replay-episodes Specification

## Purpose
TBD - created by archiving change preserve-history-replay-episode-context. Update Purpose after archive.

## Requirements

### Requirement: History Records Preserve Full Episode List and Detail Context
When recording video playback history, the client MUST persist the current series episode list, active episode index, and any detail-page `inlineRule` / `detailExtra` parameters in `hk_history.extra_json`.

#### Scenario: Playing an episode in a multi-episode series persists full episode context
- **WHEN** a user plays episode 6 of a 40-episode series in `PlayerPage` (launched from `HomePage` or `DetailPage`)
- **THEN** `recordHistory` encodes the compact episode list, `episodeIndex`, `inlineRule`, and `detailExtra` into `extra_json`

### Requirement: History Replay Restores Full Episode List Instead of Single Episode
Replaying a series from history MUST restore the full episode list (enabling episode drawer, previous/next switching, and auto-next) both via live detail reload and via direct-player or offline fallback.

#### Scenario: Direct-to-player history replay restores saved episodes
- **WHEN** a history entry replays directly to `/player` with saved `episodes` in `extra_json`
- **THEN** `/player` receives the saved `episodes` list and matched `initialEpisodeIndex`

#### Scenario: Detail-page history replay preserves `inlineRule` / `detailExtra` and falls back to saved episodes
- **WHEN** a history entry replays via `/detail`
- **THEN** `/detail` receives `inlineRule` and `RuleItem.extra` so parameterized or `@rule=` detail pages reload live episodes
- **AND** if live detail loading returns empty or fails, `DetailRuleLoader` falls back to `fallbackEpisodes` rather than degrading to a single episode
