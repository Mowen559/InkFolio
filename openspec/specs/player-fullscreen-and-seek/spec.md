# player-fullscreen-and-seek Specification

## Purpose
TBD - created by archiving change enhance-player-fullscreen-and-progress-seek. Update Purpose after archive.

## Requirements

### Requirement: Progress Bar Click and Drag Seeking Without Pausing
Clicking or dragging anywhere on the video progress bar on PC or mobile MUST seek to the target timestamp without pausing playback.

#### Scenario: Clicking the progress bar seeks immediately while continuing playback
- **WHEN** a video is playing on PC or mobile and the user clicks or taps a position on the progress bar
- **THEN** the player seeks to the corresponding timestamp
- **AND** playback state is NOT toggled to paused
- **AND** dragging shows smooth preview time and commits a single seek on release

### Requirement: Enhanced Fullscreen Interaction on PC and Mobile
The player MUST provide responsive, conflict-free controls in fullscreen mode across PC and mobile form factors.

#### Scenario: Desktop fullscreen ergonomics
- **WHEN** the player is in fullscreen on desktop
- **THEN** the mouse cursor auto-hides when controls are hidden
- **AND** scrolling the mouse wheel adjusts volume with OSD feedback
- **AND** Left/Right arrow keys seek when control-bar focus navigation is not active

#### Scenario: Mobile fullscreen ergonomics
- **WHEN** the player is in fullscreen on mobile
- **THEN** tapping the top-left Back button exits fullscreen before popping the player route
- **AND** vertical brightness/volume swipes ignore the top and bottom 36px OS gesture edges
- **AND** tapping control bar whitespace does not leak to the video surface
