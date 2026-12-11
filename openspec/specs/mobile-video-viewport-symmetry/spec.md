# mobile-video-viewport-symmetry Specification

## Purpose
TBD - created by archiving change fix-mobile-video-asymmetric-offset. Update Purpose after archive.

## Requirements

### Requirement: Full Physical Screen Edge-to-Edge Cutout Symmetry on Android
The Android host window and Flutter player SHALL extend into short-edge display cutouts and use edge-to-edge layout so video frames render strictly centered and symmetrical in both portrait and landscape orientations.

#### Scenario: Landscape fullscreen playback on punch-hole phone renders centered
- **WHEN** video playback runs in landscape or fullscreen mode on an Android phone with a display cutout
- **THEN** `windowLayoutInDisplayCutoutMode` is configured as `shortEdges` with edge-to-edge windowing, preventing one-sided letterbox shift, and `Video` fills the full physical viewport centered at `Alignment.center`.

#### Scenario: Portrait and auto-rotated landscape playback keep video aligned to screen center
- **WHEN** `PlayerPage` renders on mobile in portrait or auto-rotated landscape
- **THEN** `Scaffold` extends behind system bars (`extendBody`, `extendBodyBehindAppBar`, `resizeToAvoidBottomInset: false`), libmpv locks `video-align-x=0` and `video-align-y=0`, and UI controls respect `SafeArea` without displacing the underlying video canvas.
