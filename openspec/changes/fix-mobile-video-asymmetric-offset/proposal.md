# Change: Fix Asymmetric Video Offset on Mobile Phones

## Why
On modern Android phones with punch-hole/notch display cutouts and asymmetric status/navigation bar heights:
1. `MainActivity.kt` and `styles.xml` do not configure `windowLayoutInDisplayCutoutMode = shortEdges` or `WindowCompat.setDecorFitsSystemWindows(window, false)`. In landscape fullscreen, Android refuses to draw into the cutout region, leaving a thick black letterbox on only one side (the camera side) and shifting the entire video visibly off-center.
2. `PlayerPage` does not enable edge-to-edge transparent system bars on entry or auto-hide system bars when rotated to landscape, and `Scaffold` lacks `extendBody` / `extendBodyBehindAppBar` / `resizeToAvoidBottomInset: false`.
3. `Video(...)` in `PlayerPage` does not explicitly bind full physical viewport `width`/`height` and `Alignment.center`, and libmpv does not explicitly lock `video-align-x=0` / `video-align-y=0`.

## What Changes
- **Android Native Cutout & Edge-to-Edge**:
  - Add `values-v28/styles.xml` and `values-night-v28/styles.xml` with `android:windowLayoutInDisplayCutoutMode = shortEdges`.
  - Update `MainActivity.kt` to configure `WindowCompat.setDecorFitsSystemWindows(window, false)`, `LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES` (API 28+), and handle `setFullscreen` in `deepcloud/window` channel to preserve cutout symmetry across orientation transitions.
- **Flutter Player Viewport Symmetry**:
  - Configure `Scaffold(extendBody: true, extendBodyBehindAppBar: true, resizeToAvoidBottomInset: false)` and `Positioned.fill` + `Video(width: screenWidth, height: screenHeight, alignment: Alignment.center, fill: Colors.black)` in `player_page.dart`.
  - Enable edge-to-edge transparent system bars in `PlayerPage.initState`, auto-apply immersive bars on landscape mobile rotation, and cleanly restore in `dispose()`.
  - Lock `video-align-x=0`, `video-align-y=0`, `keepaspect=yes` in `player_config.dart`.
  - Wrap lock control button in `SafeArea` so controls avoid the cutout while the video canvas remains strictly centered on the full physical screen.

## Impact
- Affected specs: `mobile-video-viewport-symmetry`
- Affected files: `android/app/src/main/res/values-v28/styles.xml`, `values-night-v28/styles.xml`, `MainActivity.kt`, `player_config.dart`, `player_page.dart`, `player_drawer_and_sheets_part.dart`, `player_state_views.dart`, plus unit/widget tests.
