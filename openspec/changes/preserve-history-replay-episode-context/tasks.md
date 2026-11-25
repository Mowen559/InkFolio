# Tasks

- [x] 1. Create and validate OpenSpec change `preserve-history-replay-episode-context`
- [x] 2. Create `HistoryEpisodeSnapshot` and wire `detailInlineRule`, `detailExtra`, and `episodes` snapshot capture across `HomePage`, `DetailPage`, `PlayerPage`, and PiP
- [x] 3. Update `HistoryReplayService`, `main.dart`, `DetailPage`, and `DetailRuleLoader` to restore full episode lists and `inlineRule`/`detailExtra` on replay
- [x] 4. Add unit tests (`history_episode_snapshot_test.dart`) and verify `flutter analyze`, `flutter test`, `openspec validate`, and `check:file-size`
