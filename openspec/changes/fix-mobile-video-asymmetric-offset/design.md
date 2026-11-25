# Design: Mobile Video Viewport Symmetry & Cutout Handling

## 1. Android Display Cutout & Edge-to-Edge Windowing
- Declare `android:windowLayoutInDisplayCutoutMode = shortEdges` in `values-v28/styles.xml` and `values-night-v28/styles.xml` for both `LaunchTheme` and `NormalTheme`.
- In `MainActivity.onCreate`:
  - Call `WindowCompat.setDecorFitsSystemWindows(window, false)` so portrait status bar / nav bar insets never push the video canvas vertically off-center.
  - On API 28+, set `window.attributes.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES`.
- In `MainActivity` `deepcloud/window` channel, support `setFullscreen(fullscreen: Boolean)` on Android to re-assert `LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES` whenever entering/exiting fullscreen (guarding against OEM ROMs resetting cutout mode on orientation change).

## 2. Flutter Player Canvas Symmetry (`player_page.dart` & `player_config.dart`)
- In `player_config.dart`: include `'video-align-x': '0'`, `'video-align-y': '0'`, `'keepaspect': 'yes'` in `buildDeepCloudStreamingProperties` so libmpv never shifts decoded frames off-center.
- In `player_page.dart`:
  - In `initState` on mobile, call `SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)` and transparent `SystemUiOverlayStyle`.
  - In `Scaffold`: set `extendBody: true`, `extendBodyBehindAppBar: true`, `resizeToAvoidBottomInset: false`.
  - Render video inside `Positioned.fill(child: RepaintBoundary(child: Video(controller: _controller, width: screenWidth, height: screenHeight, fit: _fitMode, alignment: Alignment.center, fill: Colors.black, ...)))`.
  - Track landscape orientation changes (`isLandscape = screenWidth > screenHeight`) on Android/iOS so natural device rotation to landscape automatically enters immersive sticky bars (avoiding one-sided status/nav bar offset even if user didn't tap the fullscreen button), and restores `edgeToEdge` in portrait / `dispose()`.
  - Wrap `PlayerStateViews.buildLockControl` in `SafeArea` so UI controls respect the punch-hole while the video stays centered across the entire physical display.
