# Adaptive Runtime Capability

## Purpose
This capability governs device profile resolution, responsive breakpoint calculation (Compact, Medium, Expanded), mobile touch gesture handling with anti-overflow protections, and TV D-Pad directional navigation with centered auto-scroll.

## Requirements

### Requirement: Responsive Breakpoint Resolution
The system SHALL evaluate screen dimensions and orientation dynamically, mapping viewport parameters to discrete profile buckets: Compact (<600dp), Medium (600-840dp), and Expanded (>840dp).

#### Scenario: Viewport Resizing and Rotation
- **WHEN** the application window is resized or device orientation flips between portrait and landscape
- **THEN** layout controllers MUST recompute grid column spans and toggle compact UI modes within a single render frame.

### Requirement: Mobile Small Screen Anti-Overflow
The system MUST prevent RenderFlex overflows on narrow screens (<600dp) by collapsing secondary top actions into modal sheets and replacing rigid expanded spacers with adaptive space-between layouts.

#### Scenario: Video Playback in Portrait Mode
- **WHEN** user plays a video on a mobile device in portrait mode (width < 600dp)
- **THEN** the top navigation bar displays back button, elastic title, cast button, danmaku switch, and a more settings button without exceeding viewport bounds.

### Requirement: TV 10-Foot Spatial Navigation
The system MUST support full remote control navigation using Directional Pad (Up/Down/Left/Right/Select/Back) on TV and set-top box form factors.

#### Scenario: Remote D-Pad Navigation
- **WHEN** user presses D-Pad arrow keys on a TV profile
- **THEN** the focus frame highlights the adjacent TvFocusable component with scale-up visual feedback and scrolls the active item into screen center.
