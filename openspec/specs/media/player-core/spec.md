# Media Player Core Capability

## Purpose
This capability defines the video playback engine, hardware accelerated decoding, M3U8 Master stream bitrate perception, control bar active keep-alive semantics, and offline playback autonomy.

## Requirements

### Requirement: Master Bitrate Perception and Top Quality Preference
The playback pipeline MUST parse multi-variant M3U8 Master playlists, evaluate physical `BANDWIDTH` attributes, and lock the highest available resolution as the primary default track.

#### Scenario: Multi-line Stream Resolution Parsing
- **WHEN** an M3U8 URL containing multiple stream variants is loaded
- **THEN** the player resolves all available resolution tracks, displays them in the quality selector, and automatically begins buffering from the track with maximum bitrate.

### Requirement: Control Bar Keep-Alive and Extended Residence
The player interface SHALL maintain on-screen controls for a minimum duration of 8 seconds before auto-dismissal, and MUST reset the countdown whenever user pointer interaction occurs.

#### Scenario: User Interaction During Control Bar Visibility
- **WHEN** user touches the control panel, scrubs the timeline, or taps a playback parameter button
- **THEN** the dismissal timer cancels and resets to 8 seconds, ensuring uninterrupted interaction.

### Requirement: Offline Playback Autonomy
The player MUST operate autonomously for local media files, Hiker video streams, and direct HTTP URLs without throwing unhandled telemetry or authentication errors when disconnected from the central server.

#### Scenario: Offline Playback Execution
- **WHEN** user plays a media item while offline or when the central backend microservices are unreachable
- **THEN** video playback initiates seamlessly and non-critical footprint telemetry degrades silently without showing error dialogs.
