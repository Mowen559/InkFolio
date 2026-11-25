# Proposal: Preserve Full Episode List & Detail Context on History Replay

## Why
When a user replays a watched series from history, the player often opens only that single episode (missing the episode list, episode drawer, previous/next buttons, and auto-next):
1. `PlayerPage` never persists `widget.episodes` or `_currentEpIndex` into `hk_history.extra_json` when recording history.
2. When launching `/player` from `HomePage` (`PageFrame`) or `DetailPage`, `inlineRule` (`@rule=`) and `pageParams`/`extra` are dropped, so reopening `/detail` from history fails to re-execute inline/parameterized detail rules and falls back to a single episode URL with `episodes: []`.
3. Direct-to-player history replay paths (`openVideoResolvable`, `openVideoFallback`, `openVideoLocal`) never pass saved `episodes` or `initialEpisodeIndex` to `/player`.

## What Changes
1. Add `HistoryEpisodeSnapshot` (`lib/core/history/history_episode_snapshot.dart`) to compactly serialize and deserialize `episodes`, `episodeIndex`, `inlineRule`, and `detailExtra` inside `hk_history.extra_json`.
2. Propagate `detailInlineRule` and `detailExtra` from `HomePage` and `DetailPage` into `PlayerPage` / `VideoPipSession`, and persist the full episode snapshot in `recordHistory`.
3. Restore `inlineRule`, `detailExtra`, and `fallbackEpisodes` in `HistoryReplayService` → `/detail` (`DetailPage` / `DetailRuleLoader`) and restore `episodes` + `initialEpisodeIndex` in `HistoryReplayService` → `/player` so history replay always retains the full series episode list.
