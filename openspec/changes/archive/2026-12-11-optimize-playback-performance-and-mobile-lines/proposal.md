# Change: Optimize Playback Performance and Mobile Line Selection Usability

## Why
1. **Playback Startup & Runtime Performance Bottlenecks**:
   - In `player_source_heal_part.dart`, `_resolveInitialTrackUrl` invokes `MultiLineRacingEngine.raceMultiLinePlayback`, writes `_currentTrack` and `_m3u8Tracks`, and then **falls through without returning**, immediately clearing `_currentTrack = null` and re-resolving every track sequentially + running `raceFastestTrack` a second time. Multi-line episodes suffer 2x–3x startup latency.
   - `PlayerPage` triggers whole-page `setState` on every libmpv `position` and `buffer` stream tick (~15–60 Hz), even when controls are hidden and danmaku is inactive, rebuilding `Scaffold`, `Video`, `DanmakuView`, and overlays unnecessarily.
   - `DanmakuView` linearly scans the entire danmaku list (`O(N)`) on every tick without `RepaintBoundary` or per-frame active-item capping.
   - `player_config.dart` does not configure fast-start libmpv/FFmpeg demuxer probe limits, platform-aware cache/readahead bounds, hardware-friendly multi-threaded decoding fallback, or transient network reconnect properties.
2. **Mobile Stacked / Unclickable Playback Lines**:
   - In `player_overlays_part.dart`, tapping the top-bar line switcher opens a non-scrollable `showModalBottomSheet` (`isScrollControlled: false`) with a raw `Column` of `ListTile`s. On mobile portrait or short landscape fullscreen screens, 5+ lines overflow/stack and become unreachable/unclickable.
   - On narrow mobile viewports (`< 460dp`), the player top bar crowds the line pill and 5 action icons into a single row, shrinking touch targets and crushing titles.
   - In `player_settings_sheets.dart`, tracks use a single horizontal row without wrapping, and in `player_episode_drawer_widgets.dart`, `PlayerEpisodeBackupBar` uses a cramped `36px` bar with compact `ChoiceChip`s and no expand-all option.
   - On rule detail/list pages, `ScrollButtonBar` (`40px` fixed single horizontal strip), `ActionButtonGroup.buildFlexButtonGroup` (unconstrained width pills), `ColTypeResolver` (`text_4`/`text_5` squeezed to ~60px columns on narrow phones), and `DetailEpisodeGrid._buildHeaderRow` (crowded header row with `聚合线路` badge) cause line buttons to pile up or shrink below comfortable mobile tap targets.

## What Changes
- **Playback Performance**:
  - Short-circuit `_resolveInitialTrackUrl` immediately when `MultiLineRacingEngine` wins with a directly playable URL (and resolve fallback direct tracks concurrently instead of sequentially).
  - Add platform-aware libmpv streaming/cache/probe/reconnect tuning properties in `player_config.dart` (applied safely per property).
  - Introduce `PlayerPlaybackClock` (`ValueNotifier`-based progress/duration/buffer/auto-next clock) + `RepaintBoundary` isolation for `Video` and `DanmakuView`, eliminating whole-page `setState` storms during playback.
  - Upgrade `DanmakuView` to support `ValueListenable<Duration>`, sorted binary-search windowing (`O(log N + K)`), and a per-frame active item cap.
- **Mobile Line Layout & Tap-Target Usability**:
  - Extract a responsive, scrollable `PlayerTrackPickerSheet` (`isScrollControlled: true`, bounded height, wrapped/grid 44dp touch targets, active badge, count header) for the player top-bar line picker.
  - Declutter the player top bar on compact mobile widths (`< 460dp`) while preserving full access via the More settings sheet.
  - Upgrade `PlayerSettingsSheets.showPlayerMoreSettings` track selector and `PlayerEpisodeBackupBar` to comfortably spaced wrapped/expandable layouts with clear line counts.
  - Upgrade `ScrollButtonBar` (taller 44dp touch height + mobile "展开全部/收起" wrapped view when many lines exist), `ActionButtonGroup.buildFlexButtonGroup` (constrained max width + min 38dp height + generous run spacing), `ColTypeResolver` (clamp narrow-screen `text_4`/`text_5` non-episode labels so line buttons never crush to ~60px), and `DetailEpisodeGrid._buildHeaderRow` (responsive wrap so `聚合线路` pill never collides with sort/cache buttons).

## Impact
- Affected specs: `playback-performance-and-mobile-lines`
- Affected files: `player_config.dart`, `player_playback_clock.dart` (new), `danmaku_view.dart`, `player_page.dart`, `player_playback_part.dart`, `player_bottom_bar_part.dart`, `player_overlays_part.dart`, `player_source_heal_part.dart`, `player_track_picker_sheet.dart` (new), `player_settings_sheets.dart`, `player_episode_drawer_widgets.dart`, `scroll_button_bar.dart`, `action_button_group.dart`, `col_type_resolver.dart`, `detail_episode_grid.dart`, plus unit & widget tests.
- Zero bundled user rules or site-specific hardcoding (strictly preserves Iron Rule 4). All source files remain ≤ 500 lines (Iron Rule 3).
