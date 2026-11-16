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

### Requirement: Protected Rule Media

The playback pipeline MUST resolve deferred video and audio links in the rule Isolate and pass the resolved media URL and its explicit request headers to the player. The rule's explicit Referer, User-Agent and Cookie apply to that media request. Protected image cache entries with different request headers MUST have separate cache keys.

#### Scenario: Play encrypted and protected HLS

- **WHEN** a rule returns a stream address with request headers
- **THEN** the player uses those headers to request the playlist, its encryption key and each segment required for playback.

#### Scenario: Advance an audiobook queue

- **WHEN** the user advances to a chapter whose address is a deferred rule action
- **THEN** the queue resolves that chapter and plays it with the headers returned for that chapter.

#### Scenario: Resolve a selected video episode

- **WHEN** a video episode offers a deferred rule action
- **THEN** the player resolves it with the selected episode position and detail URL before opening the media source.

### Requirement: Full-Pipeline Real Playback Closed-Loop Regression Testing
The system MUST support full-pipeline automated verification of mobile Hiker rule execution, dynamic lazyRule sandbox evaluation, real media stream decoding, and continuous next-episode hand-off.

#### Scenario: Native Video Decoding and Playback Advancement Verification
- **WHEN** an episode item with lazyRule or direct video stream is selected from DetailPage
- **THEN** the system SHALL navigate to PlayerPage, resolve the media stream via sandbox or network pipeline, open the stream in native player (such as libmpv), decode non-zero dimensions (`width > 0 && height > 0`), and advance media playback position by at least 450 milliseconds (`advancedMs >= 450`).

#### Scenario: Continuous Next-Episode Callback and Playback Hand-off
- **WHEN** user or automation triggers the player's next episode control
- **THEN** the system SHALL evaluate the subsequent episode's lazyRule, resolve the fresh stream, decode video frames, and advance media playback position by at least 450 milliseconds.

#### Scenario: Stale CDN Token Eviction on Self-Healing
- **WHEN** playback is blocked or fails due to expired CDN tokens (e.g. HTTP 403)
- **THEN** the self-healing recovery pipeline MUST clear the rule's cached playback variables before re-evaluating the lazy action to guarantee obtaining fresh playback credentials.
