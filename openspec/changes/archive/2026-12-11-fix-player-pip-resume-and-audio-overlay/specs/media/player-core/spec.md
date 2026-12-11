# Delta Spec: Media Player Core Capability

## ADDED REQUIREMENTS

### Requirement: Playback Resume and History Recovery Closed-Loop
The media playback system SHALL preserve playback progress continuously across in-app picture-in-picture (PiP) transitions, episode list re-entries, and history navigation routes.

#### Scenario: Return to full player from mini window via episode list
- **GIVEN** an active in-app floating video session playing at position T (> 0 seconds)
- **WHEN** user navigates into the series detail page and taps the currently playing episode item
- **THEN** the client restores the existing active session without disposing of the underlying player or resetting the position to 0.

#### Scenario: Resume playback from history entries
- **GIVEN** a playback record stored in the local database with progress P (> 3 seconds)
- **WHEN** user taps the history item to navigate through the detail page into the player
- **THEN** the progress P is passed through the route arguments as `initialPosition` and applied to the player without zero-second overwrites.

### Requirement: Global Floating Audio Overlay and Lifecycle Resilience
The audio playback subsystem SHALL provide a global floating player bar rendered at the application root overlay, persisting across all routes and surviving app background-foreground lifecycle transitions.

#### Scenario: App returns from desktop while audio is active
- **GIVEN** an active audio track playing or paused in `AudioService`
- **WHEN** user leaves the app to the system desktop and returns to the app
- **THEN** the floating audio bar remains visible on top of the current screen with synchronized playback controls and progress.
