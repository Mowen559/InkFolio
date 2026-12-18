# auto-danmaku-and-lyric-recognition Specification

## Purpose
TBD - created by archiving change feat-auto-danmaku-and-lyric-recognition. Update Purpose after archive.

## Requirements

### Requirement: Multi-Stage Automatic Danmaku Recognition and Loading
The Flutter video player SHALL automatically identify and load episode danmaku via a silent, fault-tolerant multi-stage pipeline covering local sibling XML, direct URL/extra sources, persistent match cache, user-installed danmaku plugins, Dandanplay (16MB hash & multi-candidate episode search via fixed Weeblify mirror), and Bilibili public WBI search fallback.

#### Scenario: Weeblify mirror request uses normalized /v2 path and multi-candidate episode lookup
- **WHEN** `DanmakuService` searches episodes through the Weeblify mirror
- **THEN** the encoded `path` parameter starts with `/v2/` (never `/api/v2/`), filters out invalid generic titles, generates season/spacing variants, and passes the `episode` parameter to support series with more than 200 episodes.

#### Scenario: Local video auto-loads sibling XML or matches via 16MB MD5 hash
- **WHEN** a local video file is played and a same-stem `.xml` file exists in the same directory
- **THEN** `DanmakuPluginProvider` automatically loads and parses the sibling `.xml` danmaku without network dependency; otherwise it computes the first-16MB MD5 hash for Dandanplay matching before falling back to title/Bilibili search.

#### Scenario: Bilibili WBI public fallback resolves episode cid and decodes XML comments
- **WHEN** Dandanplay returns no match or is rate-limited
- **THEN** `BilibiliDanmakuClient` searches via WBI-signed public API (or direct BV号), matches the target episode `cid` from `pagelist`, decodes the XML comment stream (including XML entity unescaping), and caches the match.

### Requirement: Multi-Source Automatic Lyric Recognition with Duration-Gated Scoring
The Flutter audio engine SHALL automatically recognize and load synchronized lyrics via a race-safe pipeline covering sibling local `.lrc` files (UTF-8/GBK), persistent offline cache, user-installed Hiker lyric rules, and parallel multi-source online matching (LRCLIB, Kuwo, Kugou, Netease, QQ) with metadata cleaning, duration-gated scoring, dual-pass recall, and audiobook protection.

#### Scenario: Local audio file auto-loads sibling LRC file
- **WHEN** a local audio file is played and a same-stem `.lrc` file exists beside it
- **THEN** `LyricMatchEngine` automatically reads (UTF-8 or GBK) and parses the sibling `.lrc` file without requiring online lookup.

#### Scenario: Duration-gated scoring rejects mismatched versions and empty credit shells
- **WHEN** multiple online lyric candidates are returned for a track with known duration
- **THEN** candidates lacking at least 3 real lyric lines score `0`, candidates with large duration mismatch (>30s) are strictly capped, and the highest-confidence valid synchronized candidate (`score >= 60`) is selected and cached.

#### Scenario: Audiobook chapters skip pop-song lyric matching and track skips are race-safe
- **WHEN** an audiobook chapter (`第X章`/`isAudiobook: true`/duration > 18 min) plays or the user skips tracks while an async lyric request is in flight
- **THEN** online pop-song lyric matching is skipped for audiobooks, and stale async lyric responses from a previous `_playRequest` are discarded.

### Requirement: Interactive Manual Search, Switching, and Local Import for Danmaku and Lyrics
Users SHALL be able to inspect the current auto-match source, manually search and switch danmaku or lyric candidates, adjust lyric timing offset, and import local `.xml`/`.lrc` files from the video and audio players.

#### Scenario: User manually searches or switches danmaku and lyrics
- **WHEN** a user opens `DanmakuMatchSheet` in the video player or `LyricMatchSheet` in the audio stage
- **THEN** they can search online candidates, pick a specific match, adjust lyric timing offset, or import a local `.xml`/`.lrc` file with immediate playback updates.

#### Scenario: Slow plugin episode action completes before its bounded timeout
- **WHEN** a user selects a plugin episode whose network fetch or local parsing takes more than 12 seconds but completes within 30 seconds
- **THEN** the client SHALL keep the rule sandbox available until the episode action returns, load the returned XML/JSON, and apply the danmaku; the episode-action timeout, sandbox timeout, and outer plugin timeout SHALL increase in that order so a shorter wrapper does not discard a valid result
- **AND** if the action exceeds 30 seconds, the client SHALL cancel the sandbox run and report a failed load without applying a late result
