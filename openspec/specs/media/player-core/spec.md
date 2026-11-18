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

### Requirement: 海阔音视频分流

客户端 MUST 对点击直链、规则求值结果和浏览器嗅探结果使用同一套音视频分类。显式播放标记优先于扩展名和规则上下文。播放载荷 MUST 保留各线路 URL 和请求头。

#### Scenario: 播放同一音频的不同入口

- **WHEN** 用户分别通过直链、规则播放载荷或浏览器嗅探播放同一音频
- **THEN** 客户端打开音频播放器并使用该音频请求头。

#### Scenario: Resolve a selected video episode

- **WHEN** a video episode offers deferred rules, nested source lists or WebView media URLs
- **THEN** the player resolves the selected source with the episode position and detail URL, keeps each source's headers and tries available alternatives when resolution fails.
- **AND** a later episode selection owns the results of its own playback request.
