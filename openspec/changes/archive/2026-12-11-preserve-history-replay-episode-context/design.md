# Design: Full-Series History Replay Context Preservation

## 1. Snapshot Format (`hk_history.extra_json`)
`HistoryEpisodeSnapshot.encodeVideoExtra(...)` stores:
- `mediaType`: `'video'`
- `episodeIndex`: active 0-based episode index
- `episodes`: compact list of `{ "title": ..., "url": ..., "primaryUrl"?: ... }` (capped at 400 entries to keep SQLite rows fast and compact)
- `inlineRule`: optional `@rule=` script from `PageFrame.inlineRule` or `DetailPage`
- `detailExtra`: optional `Map<String, dynamic>` (`pageParams` / `rootItem.extra`)

## 2. Capture Pipeline
- `HomePage` (`home_actions_part.dart`): passes `detailInlineRule: topFrame?.inlineRule` and `detailExtra: topFrame?.pageParams ?? topFrame?.parentItem?.extra` alongside `episodes` and `initialEpisodeIndex`.
- `DetailPage` (`detail_playback_router.dart`): passes `detailUrl: rawTargetUrl` (preserving `@rule=`) and `detailExtra: rootItem.extra` alongside `episodes`.
- `PlayerPage` (`player_playback_part.dart`), `VideoPipManager`, and `GlobalVideoPipOverlay`: encode `extraJson` via `HistoryEpisodeSnapshot.encodeVideoExtra(...)` on every `recordHistory` write.

## 3. Replay Pipeline
- **`openDetailAutoPlay` (`/detail`)**:
  - Passes `RuleItem(..., extra: detailExtra)`, `inlineRule`, `fallbackEpisodes`, `fallbackEpisodeIndex`, and `fallbackVideoUrl`.
  - `DetailRuleLoader` loads the live detail page first (getting fresh episodes + newly released updates); if live loading yields 0 episodes or throws, it populates `episodes` from `fallbackEpisodes` and auto-plays at `fallbackEpisodeIndex` with the full episode list intact.
- **Direct `/player` replay (`openVideoLocal` / `openVideoResolvable` / `openVideoFallback`)**:
  - Restores `episodes` and `initialEpisodeIndex` from `HistoryEpisodeSnapshot` directly into `/player` arguments.
