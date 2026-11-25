## 1. Specification & Validation
- [x] 1.1 Author OpenSpec `proposal.md`, `design.md`, `specs/`, and `tasks.md`
- [x] 1.2 Run `openspec validate fix-mobile-video-asymmetric-offset`

## 2. Android Cutout & Edge-to-Edge Native Fix
- [x] 2.1 Add `values-v28/styles.xml` and `values-night-v28/styles.xml` with `windowLayoutInDisplayCutoutMode = shortEdges`
- [x] 2.2 Update `MainActivity.kt` with `WindowCompat.setDecorFitsSystemWindows(window, false)`, `LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES`, and `setFullscreen` handler

## 3. Flutter Player Viewport & Alignment Symmetry
- [x] 3.1 Lock `video-align-x=0`, `video-align-y=0`, `keepaspect=yes` in `player_config.dart`
- [x] 3.2 Update `player_page.dart`, `player_drawer_and_sheets_part.dart`, and `player_state_views.dart` for full-viewport centered `Video`, edge-to-edge / auto-landscape immersive bars, and `SafeArea` lock control

## 4. Verification
- [x] 4.1 Add unit & widget tests covering mpv center alignment and `PlayerPage` full-viewport video symmetry
- [x] 4.2 Run `flutter analyze`, `flutter test`, `openspec validate`, and `npm run check:file-size`
