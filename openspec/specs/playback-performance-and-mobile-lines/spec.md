# playback-performance-and-mobile-lines Specification

## Purpose
TBD - created by archiving change optimize-playback-performance-and-mobile-lines. Update Purpose after archive.

## Requirements

### Requirement: Multi-Line Racing Short-Circuit and Streaming Engine Tuning
The video player SHALL avoid redundant source resolution after a multi-line race succeeds and SHALL configure libmpv/FFmpeg with platform-aware fast-start, buffering, and reconnect properties.

#### Scenario: Multi-line race winner short-circuits duplicate resolution
- **WHEN** an episode payload contains multiple playback lines and `MultiLineRacingEngine` returns a directly playable winning URL
- **THEN** `_resolveInitialTrackUrl` immediately adopts the winning track and headers, retains remaining candidate tracks for failover/switching, and returns the winning URL without re-resolving all tracks or re-running `raceFastestTrack`.

#### Scenario: Platform-aware libmpv streaming properties are applied safely
- **WHEN** `configurePlayerDirectAndUa` initializes a player on mobile or desktop
- **THEN** libmpv streaming properties (cache, readahead, bounded demuxer bytes, fast lavf probe/analyze duration, multi-thread lavc decode fallback, TLS tolerance, and stream reconnect flags) are configured without aborting if an individual property is unsupported.

### Requirement: Isolated High-Frequency Playback Clock and Indexed Danmaku Rendering
The player SHALL isolate frequent playback position and buffer ticks from whole-page `setState` rebuilds and SHALL render danmaku with indexed window selection and an active item cap.

#### Scenario: Fullscreen playback with hidden controls avoids whole-page rebuild storms
- **WHEN** video playback advances while controls are hidden and danmaku is inactive or empty
- **THEN** `PlayerPlaybackClock` updates raw playback progress and auto-next countdown state without invoking whole-page `setState` on every engine position/buffer tick.

#### Scenario: DanmakuView selects active window via binary search and caps density
- **WHEN** `DanmakuView` renders against a large danmaku list (e.g., thousands of entries)
- **THEN** active items within the 6-second window are selected via binary search (`O(log N + K)`), capped at a safe per-frame maximum, and isolated in a `RepaintBoundary`.

### Requirement: Mobile-Friendly Unstacked Line Selection Across Player and Rule Pages
All playback line selectors in the player and rule detail/list pages SHALL remain cleanly spaced, scrollable or expandable, and reliably tappable on narrow portrait and short landscape mobile screens.

#### Scenario: Player top-bar line picker handles many lines without overflow on mobile
- **WHEN** a user taps the player line switcher on a mobile portrait (`360x640`) or short landscape (`640x360`) screen with 10+ tracks
- **THEN** a bounded, scrollable `PlayerTrackPickerSheet` opens with comfortably spaced (`>= 44dp` height) tappable line items and zero overflow or unclickable stacking.

#### Scenario: Rule page line bars and multi-column line labels stay tappable on mobile
- **WHEN** a rule emits many `scroll_button` lines, `flex_button` lines, or multi-character `text_4`/`text_5` line items on a narrow mobile viewport
- **THEN** `ScrollButtonBar` provides comfortable touch height and an expand-to-wrap toggle when many items exist, `ActionButtonGroup` constrains pill widths with clean spacing, and `ColTypeResolver` clamps narrow-screen non-episode `text_4`/`text_5` columns so each line button remains legible and tappable.
