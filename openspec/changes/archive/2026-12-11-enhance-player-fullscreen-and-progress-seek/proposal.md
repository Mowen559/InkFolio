# Proposal: Fix Progress Bar Click-to-Seek Pause Bug & Enhance Fullscreen Player Interactions

## Why
1. **Clicking/tapping the progress bar pauses playback on both PC and Mobile**:
   - `_PlayerBottomBarPart._buildProgressSlider` wraps the `Slider` inside a `TvFocusable` with `onTap: () { _player.playOrPause(); _startHideTimer(); }`.
   - Because `TvFocusable` renders an `InkWell(onTap: widget.onTap)`, any mouse click or touch tap on the progress bar area fires `playOrPause()` and pauses the video instead of cleanly seeking.
   - Dragging the slider also calls `_userSeek` on every `onChanged` frame, causing redundant mid-drag seeks.
2. **Fullscreen interaction friction on PC and Mobile**:
   - Tapping blank areas inside top/bottom control bars leaks taps to the underlying video `GestureDetector`.
   - In PC fullscreen, the mouse cursor stays visible when controls auto-hide; mouse wheel volume control is missing; Left/Right arrow keys stop working whenever controls are visible (`_showControls == true`) even when focus is not on a control button; Up/Down volume adjustment is asymmetric.
   - In mobile fullscreen, the top-left Back button exits the player instead of exiting fullscreen first; screen-lock button does not auto-hide when locked; vertical brightness/volume swipes conflict with top/bottom OS gesture zones; the fullscreen bottom bar wastes the left third with an empty `Expanded`.

## What Changes
1. Remove `onTap: playOrPause` from the `TvFocusable` wrapping `_buildProgressSlider` (retaining TV remote OK/Enter/Space via `_handleProgressBarKeyEvent`).
2. Add smooth scrub-preview + single-commit seek on `Slider` (`onChangeStart` / `onChanged` / `onChangeEnd`), PC hover timestamp tooltip over the progress bar, and gesture absorption on top/bottom control bars.
3. Add `PlayerInteractionMath` (`lib/core/player/player_interaction_math.dart`) and enhance fullscreen interactions:
   - Auto-hide desktop cursor in fullscreen when controls are hidden;
   - Desktop mouse wheel volume control (`±5%` with OSD);
   - Fix Left/Right seek & Up/Down volume keyboard shortcuts when controls are visible without control-bar focus;
   - Top-left back button exits fullscreen first when `_isFullscreen == true`;
   - Screen-lock auto-hide timer when locked;
   - 36px top/bottom edge exclusion on vertical brightness/volume gestures;
   - Balanced left-to-right fullscreen bottom bar layout (playback controls on left, episodes/speed/fit/more/fullscreen on right, plus desktop mute/volume indicator).
