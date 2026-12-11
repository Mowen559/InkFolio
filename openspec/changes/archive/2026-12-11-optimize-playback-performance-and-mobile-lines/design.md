# Design: Playback Performance & Mobile Line Selection

## 1. Playback Performance Architecture

### 1.1 Multi-Line Racing Short-Circuit (`player_source_heal_part.dart`)
- When `entries.length > 1`, `MultiLineRacingEngine.instance.raceMultiLinePlayback` returns a `MultiLineRaceWinner`.
- Define a testable decision helper `isDirectlyPlayableRaceWinner(MultiLineRaceWinner winner)`:
  - True iff `winner.isMultiLine && winner.playUrl.trim().isNotEmpty && !needsHikerVideoResolution(winner.playUrl)`.
- When true:
  - Ensure `User-Agent` header defaults to `AppHttpClient.platformDefaultUa` if absent.
  - Clear `_failedTrackUrls`, set `_currentTrack`, `_currentHeaders`, and `_m3u8Tracks` (preserving all remaining candidate tracks for failover/switching).
  - Return `winner.playUrl` immediately without falling through to re-resolve or run `raceFastestTrack` again.
- When fallback path is entered and `tracks.every((t) => !needsHikerVideoResolution(t.url))`, resolve tracks via `Future.wait` instead of sequential `for` awaits.

### 1.2 libmpv Streaming & Decoding Tuning (`player_config.dart`)
- Provide pure helper `buildDeepCloudStreamingProperties({required bool isMobile})` returning a `Map<String, String>`:
  - `cache`: `'yes'`
  - `cache-secs`: `isMobile ? '25' : '45'`
  - `demuxer-readahead-secs`: `isMobile ? '20' : '35'`
  - `demuxer-max-bytes`: `isMobile ? '40MiB' : '96MiB'`
  - `demuxer-max-back-bytes`: `isMobile ? '12MiB' : '32MiB'`
  - `demuxer-lavf-probesize`: `'524288'`
  - `demuxer-lavf-analyzeduration`: `'1.5'`
  - `vd-lavc-fast`: `'yes'`
  - `vd-lavc-threads`: `'0'`
  - `network-timeout`: `'15'`
  - `tls-verify`: `'no'`
  - `stream-lavf-o`: `'reconnect=1,reconnect_streamed=1,reconnect_delay_max=3'`
- Apply each property defensively inside `configurePlayerStreamingPerformance` (called from `configurePlayerDirectAndUa`), ignoring individual unsupported-property failures so playback never regresses on older mpv builds.
- Make `buildDeepCloudPlayerConfiguration` default `bufferSize` platform-aware (`40 MiB` on mobile, `64 MiB` on desktop).

### 1.3 Eliminating Per-Frame Full-Page `setState` (`player_playback_clock.dart`)
- `PlayerPlaybackClock` owns four `ValueNotifier`s:
  - `position` (`Duration`), `duration` (`Duration`), `buffer` (`Duration`), `autoNextRemainingSeconds` (`int`, `-1` when outside countdown window).
- Raw `_position` / `_duration` / `_bufferPosition` fields continue to mirror latest engine values synchronously for seeks, PiP handoff, and history recording.
- `updatePosition(Duration pos, {required bool danmakuActive, required bool controlsVisible, bool force = false})`:
  - Always updates raw state and `autoNextRemainingSeconds` (notifying only when integer countdown `1..15` changes or exits).
  - When `danmakuActive`: throttles `position` notifier to ~50ms (~20Hz smooth scrolling without 60Hz rebuild waste).
  - When `!danmakuActive && controlsVisible`: notifies `position` only when integer second changes (`pos.inSeconds != lastNotifiedSecond`) or `force == true`.
  - When `!danmakuActive && !controlsVisible && !force`: skips `position` notification completely (zero widget rebuilds during clean fullscreen playback!).
- `updateBuffer(Duration buf, {required bool controlsVisible, bool force = false})`:
  - Only notifies `buffer` when `controlsVisible` (or `force`) and buffer second changes.
- `Video(...)` is wrapped in `RepaintBoundary`.
- `_buildProgressSlider` wraps its slider & time texts in `ListenableBuilder` listening to `[_clock.position, _clock.duration, _clock.buffer]`.
- Auto-next overlay listens to `_clock.autoNextRemainingSeconds` via `ValueListenableBuilder<int>`.

### 1.4 High-Performance `DanmakuView` (`danmaku_view.dart`)
- Convert `DanmakuView` to `StatefulWidget` caching a time-sorted copy of `widget.danmakuList` whenever list identity/length changes.
- Accept optional `ValueListenable<Duration>? positionListenable` (falling back to `widget.currentPosition` for full backward compatibility).
- Implement `DanmakuView.selectActiveItems(List<DanmakuItem> sortedItems, double curSec, {double windowSec = 6.0, int maxVisible = 48})` using binary search (`lowerBound` for `curSec - windowSec`) and capping rendered items at `maxVisible`.
- Wrap output in `RepaintBoundary`.

## 2. Mobile Line Layout & Tap-Target Architecture

### 2.1 Player Line Picker Sheet (`player_track_picker_sheet.dart`)
- Extract `PlayerTrackPickerSheet.show(...)` with `isScrollControlled: true` and `BoxConstraints(maxHeight: media.size.height * 0.72)`.
- Render lines inside a scrollable `Wrap(spacing: 10, runSpacing: 10)` (or responsive 2-column/chip grid) where every line button has `minHeight: 44`, `maxWidth: maxTileWidth`, ellipsis overflow handling, and clear active indicator.
- Works without overflow on both 360x640 portrait and 640x360 landscape mobile screens even with 20+ lines.

### 2.2 Player Top Bar, More Settings, and Episode Backup Bar
- In `player_overlays_part.dart`: on ultra-narrow screens (`screenWidth < 460`), hide `Danmaku` & `Fit` icons from the crowded top bar (keeping `Back`, `Title`, `Line Pill` with count indicator & `minHeight: 34`, `PiP`, `Cast`, `More`), and include a quick Danmaku switch inside `PlayerSettingsSheets.showPlayerMoreSettings`.
- In `player_settings_sheets.dart`: render `m3u8Tracks` inside a bounded scrollable `Wrap(spacing: 8, runSpacing: 8)` with line count badge (`共 N 条`) and comfortable chip sizing.
- In `player_episode_drawer_widgets.dart`: upgrade `PlayerEpisodeBackupBar` to a `StatefulWidget` with comfortable `42dp` bar height, count header, and an `展开全部 / 收起` toggle when `lines.length > 3` that expands into a scrollable `Wrap` (`maxHeight: 156`).

### 2.3 Rule Pages: `ScrollButtonBar`, `ActionButtonGroup`, `ColTypeResolver`, `DetailEpisodeGrid`
- `ScrollButtonBar`:
  - Increase row height to `44dp` with `minHeight: 36` pills.
  - On narrow viewports (`availableWidth < 600`) when `group.length >= 6`, display a compact right-side `展开/收起` toggle button that switches between single-row horizontal scroll and a clean multi-row `Wrap(spacing: 8, runSpacing: 10)` so stacked/off-screen lines are 100% reachable with one tap.
- `ActionButtonGroup.buildFlexButtonGroup`:
  - Use `LayoutBuilder` to constrain each pill with `minHeight: 38` and `maxWidth: (constraints.maxWidth - 4).clamp(120.0, 320.0)` and `runSpacing: 10` so long line names never overflow or stack awkwardly on mobile.
- `ColTypeResolver._resolveResponsiveSpan`:
  - Add narrow-mobile (`availableWidth < 480`) protection for `text_4` / `text_5`: when an item is a non-short-episode text label (`cleanPlain.length > 4`), clamp its column count to at most 3 columns (`span = gridCrossAxisCount ~/ 3`) so line buttons get ~100dp+ width instead of ~60dp! Short numeric episode tiles (`1`, `02`, `第1集`, `EP01`) retain their compact 4–5 column grid.
- `DetailEpisodeGrid._buildHeaderRow`:
  - Use a responsive `Wrap` / two-tier layout on narrow widths (`< 420dp`) so the `聚合线路 (N线)` toggle badge never gets squeezed or overlaps with `正序` / `缓存` buttons.
