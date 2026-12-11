# Design: Progress Bar Tap-to-Seek & Fullscreen Interaction Upgrade

## 1. Progress Bar Interaction
- **Root Cause Removal**: `TvFocusable` around `_buildProgressSlider` sets `onTap: null`. TV remote D-Pad focus & OK/Select/Enter/Space toggle remain handled by `_handleProgressBarKeyEvent`.
- **Smooth Scrubbing & Tap-to-Seek**:
  - Track `_isScrubbingSlider` and `_scrubPreviewPosition` in `_PlayerPageState`.
  - `Slider.onChangeStart`: sets `_isUserSeeking = true`, `_isScrubbingSlider = true`, `_scrubPreviewPosition`, cancels hide timer.
  - `Slider.onChanged`: updates `_scrubPreviewPosition` and displays live OSD preview without invoking libmpv seek on every drag frame.
  - `Slider.onChangeEnd`: commits `_userSeek(target)` once, updates `_position = target` immediately, clears `_isScrubbingSlider`, restarts hide timer. Never toggles play/pause.
- **PC Hover Preview**: Wrap `Slider` inside `LayoutBuilder` + `MouseRegion(cursor: SystemMouseCursors.click)` to display a compact floating timestamp badge above the hovered point on desktop.
- **Control Bar Gesture Isolation**: Wrap top/bottom bars in opaque `GestureDetector(onTap: _startHideTimer, onDoubleTap: () {})` so clicks on bar whitespace never bubble to the video surface.

## 2. Fullscreen UX Enhancements
- **Helper Module**: `lib/core/player/player_interaction_math.dart` provides pure testable helpers for progress ratio -> `Duration`, swipe seek calculation, vertical edge-zone guard (`edgeInset = 36.0`), and direct keyboard shortcut eligibility (`!focusOnControls`).
- **Desktop Fullscreen**:
  - `MouseRegion.cursor` switches to `SystemMouseCursors.none` when `_isFullscreen && !_showControls && !_showEpisodeDrawer`.
  - `Listener.onPointerSignal` handles `PointerScrollEvent` for smooth ±5% volume adjustment with OSD.
  - `ArrowLeft`/`ArrowRight` seek ±10s whenever `!_focusOnControls` (even if mouse hover revealed controls); `ArrowDown` decreases volume by 10% on desktop when `!_focusOnControls` (TV keeps opening controls on `ArrowDown`).
- **Mobile Fullscreen**:
  - Top-left back button invokes `_handleBackAction()` (exits fullscreen first if `_isFullscreen`, pops page otherwise).
  - Screen-lock auto-hides the lock icon after 3s even while `_isLocked == true`.
  - Vertical drag ignores touches starting within 36px of top/bottom edges to avoid OS notification/home gesture collisions.
  - Fullscreen bottom control row places primary transport controls on the left (with desktop mute toggle) and feature pills (`选集`, `倍速`, `画面比例`, `更多`, `全屏`) on the right.
