## 1. Specification & Validation
- [x] 1.1 Author OpenSpec `proposal.md`, `design.md`, `specs/`, and `tasks.md`
- [x] 1.2 Run `openspec validate optimize-playback-performance-and-mobile-lines`

## 2. Playback Performance Optimization
- [x] 2.1 Add `buildDeepCloudStreamingProperties` & `configurePlayerStreamingPerformance` and platform-aware default buffer size in `lib/core/player/player_config.dart`
- [x] 2.2 Create `lib/core/player/player_playback_clock.dart` to isolate frequent position/buffer/auto-next updates from whole-page `setState`
- [x] 2.3 Fix duplicate multi-line resolution bug in `lib/presentation/pages/player/player_source_heal_part.dart` and parallelize direct-track fallback resolution
- [x] 2.4 Upgrade `lib/presentation/components/danmaku_view.dart` with `ValueListenable<Duration>`, sorted binary-search windowing, max-visible cap, and `RepaintBoundary`
- [x] 2.5 Wire `PlayerPlaybackClock` and `RepaintBoundary` in `player_page.dart`, `player_playback_part.dart`, `player_bottom_bar_part.dart`, and `player_overlays_part.dart` while keeping `player_page.dart` <= 500 lines

## 3. Mobile Line Stacking & Tap-Target Usability
- [x] 3.1 Create scrollable, responsive `lib/presentation/pages/player/player_track_picker_sheet.dart` and wire into `player_overlays_part.dart`
- [x] 3.2 Declutter ultra-narrow player top bar (`< 460dp`) in `player_overlays_part.dart` and upgrade `player_settings_sheets.dart` track selector to scrollable `Wrap` + quick danmaku switch
- [x] 3.3 Upgrade `PlayerEpisodeBackupBar` in `player_episode_drawer_widgets.dart` with comfortable 42dp touch height and expand-all wrap mode
- [x] 3.4 Upgrade `ScrollButtonBar`, `ActionButtonGroup.buildFlexButtonGroup`, `ColTypeResolver`, and `DetailEpisodeGrid._buildHeaderRow` so mobile lines never stack or squish below tappable size

## 4. Tests & Verification
- [x] 4.1 Add unit & widget tests in `test/playback_perf_and_mobile_lines_test.dart`
- [x] 4.2 Run `flutter analyze`, `flutter test`, `openspec validate`, and `npm run check:file-size`
