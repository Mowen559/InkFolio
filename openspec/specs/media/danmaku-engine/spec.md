# Danmaku Engine Capability

## Purpose
This capability defines the real-time bullet comment (danmaku) rendering pipeline, dual-gateway failover protocol (Weeblify mirror priority + Dandanplay official channel hot standby), and 60fps track-based animation layout.

## Requirements

### Requirement: Dual Gateway Failover Protocol
The danmaku fetch service MUST prioritize the authentication-free Weeblify mirror, and automatically trip circuit breakers upon encountering HTTP 429 rate limits to failover smoothly to the official signed channel.

#### Scenario: Rate Limit Circuit Breaking
- **WHEN** the primary danmaku endpoint responds with HTTP 429 Too Many Requests
- **THEN** the system triggers a 60-second circuit breaker and transparently routes subsequent queries to the secondary mirror.

### Requirement: Track-Based 60fps Collision Prevention
The rendering view SHALL calculate line collisions dynamically, assigning concurrent danmaku elements into distinct vertical tracks without overlap or frame stutter.

#### Scenario: High Density Danmaku Bursts
- **WHEN** over 50 danmaku items are scheduled across a 2-second timestamp window
- **THEN** the engine distributes items across available vertical tracks and renders smoothly at 60 frames per second.
