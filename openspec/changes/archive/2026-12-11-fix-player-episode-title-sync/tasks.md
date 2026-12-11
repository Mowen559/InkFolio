## 1. Specification & Validation
- [x] 1.1 Author OpenSpec `proposal.md`, `design.md`, `specs/`, and `tasks.md`
- [x] 1.2 Run `openspec validate fix-player-episode-title-sync`

## 2. Dynamic Episode Title Synchronization
- [x] 2.1 Enhance `HistoryDisplayFormatter.extractSeriesAndEpisode` for separator-delimited numeric episode suffixes
- [x] 2.2 Add dynamic title helpers and refresh MediaSession/AgentContext on `_switchEpisode` in `player_playback_part.dart`
- [x] 2.3 Update `player_overlays_part.dart`, `player_drawer_and_sheets_part.dart`, and `global_video_pip_overlay.dart` to use dynamic current-episode titles

## 3. Verification
- [x] 3.1 Add unit tests in `test/history_episode_snapshot_test.dart`
- [x] 3.2 Run `flutter analyze`, `flutter test`, `openspec validate`, and `npm run check:file-size`
