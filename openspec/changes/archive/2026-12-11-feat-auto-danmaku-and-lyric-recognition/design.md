# Design: Flutter Auto Danmaku & Lyric Recognition

## 1. Danmaku Multi-Stage Auto-Recognition Pipeline

### 1.1 Title & Episode Normalization (`danmaku_matcher_utils.dart`)
- Port proven `deepcloud-ui` normalization rules:
  - `cleanDanmakuSearchTitle(raw)`: strips video extensions, resolution/codec tags, bracketed spec tags (`[4K]`, `【国语】`, `【更新至...】`), extracts leading `【剧名】`, strips trailing bare episode numbers.
  - `extractEpisodeNumber(raw)`: recognizes `第X集/话/期`, `EP07`/`E7`, bracket/space delimited numbers, and bare numbers.
  - `isInvalidDanmakuCandidate(raw)`: rejects system reserved words, bare episode tokens, range folders (`201-213`), cloud-drive labels, quality specs (`4K`, `蓝光`), version/line labels (`正片`, `线路1`), and pure ASCII non-CJK folder codes.
  - `buildDanmakuSearchCandidates(seriesTitle, fallbackTitle)`: produces ordered variants (clean name, `年番` spaced/unspaced toggle, stripped season suffix `第X季`/`S2`/`年番`).
  - `computeLocalFile16MbMd5(filePath)`: reads up to first `16 * 1024 * 1024` bytes from a real local file and computes lowercase MD5 using `package:crypto`.

### 1.2 Weeblify Mirror Fix & Dandanplay Client (`danmaku_service.dart`)
- Fix `_buildRequestUrl`: strip leading `/api/` before passing to Weeblify so `path=/v2/search/episodes?...` (matching `deepcloud-ui/dandanplay.js`).
- Add `matchByFileHash({fileName, fileHash, fileSize})` (`POST /v2/match`) with title-relatedness check when `isMatched == false`.
- Upgrade `_matchEpisodeId`: iterate `buildDanmakuSearchCandidates`, trying:
  1. `/v2/search/episodes?anime=<cand>&episode=<ep>` (bypasses 201-episode truncation),
  2. `/v2/search/episodes?anime=<cand> <ep>` compound query,
  3. `/v2/search/episodes?anime=<cand>` full list lookup.
- Expose `searchAnimeEpisodes(keyword, {episode})` for manual picker UI.

### 1.3 Bilibili Public WBI Fallback (`bilibili_danmaku_client.dart`)
- Fetch & cache WBI `img_key` + `sub_key` from `https://api.bilibili.com/x/web-interface/nav`, build `mixinKey` with standard 64-byte permutation table, sign query with `wts` + MD5 `w_rid`.
- Support direct `BVxxxxxxxxxx` lookup via `/x/web-interface/view?bvid=...` and search via `/x/web-interface/wbi/search/type`.
- Resolve `cid` via `/x/player/pagelist?bvid=...` matching target episode number.
- Fetch `https://comment.bilibili.com/{cid}.xml` as raw bytes and safely decode UTF-8 / raw-deflate / zlib / gzip XML using `DanmakuItem.parseXmlDanmaku` (with XML entity unescaping).

### 1.4 5-Stage Orchestrator & Cache (`danmaku_plugin_provider.dart` + `danmaku_match_cache.dart`)
- **Stage 0**: Direct `;danmaku=` / `extra['danmaku']` OR sibling local `.xml` file matching local video stem.
- **Stage 1**: SQLite KV cache (`danmaku_match_cache_v1:<key>`) with dirty generic-stem eviction.
- **Stage 2**: User-installed local Hiker danmaku rule (`dm盒子` / `弹幕`).
- **Stage 3**: Dandanplay (16MB MD5 hash match for local physical files -> multi-candidate & episode-param search via Weeblify mirror + 429 breaker).
- **Stage 4**: Bilibili public WBI search -> `pagelist` -> XML comments.
- Successful Dandanplay/Bilibili matches are persisted to cache for instant reload.

## 2. Lyric Multi-Source Auto-Recognition Engine

### 2.1 Metadata Cleaning, Reality Gating & Scoring (`lyric_matcher_cleaner.dart`)
- `cleanTrackMetadata(rawTitle, rawArtist)`: strips audio extensions, track number prefixes, quality tags (`[320K]`, `【无损FLAC】`), extracts version tags (`live`, `remix`, `instrumental`, `acoustic`, `cover`), splits `"歌手 - 歌名"` when artist is unknown/generic.
- `hasActualLyricContent(lrcText)`: rejects empty or credit-only shells (requires >= 3 real non-credit lyric lines).
- `isAudiobookTrack(title, artist, durationSec, {isAudiobook})`: detects explicit audiobook flags, chapter patterns (`第X章/回/集`), spoken-word keywords, or duration > 18 minutes so spoken chapters skip pop song lyric searches.
- `calculateDurationGatingFactor(targetSec, candSec)` & `scoreLyricCandidate(...)`: Levenshtein normalized similarity (`0.55 * title + 0.45 * artist + versionBonus`), multiplied by duration gating factor and capped by mismatch hard ceiling (`<=2s: 100`, `<=5s: 95`, `<=10s: 80`, `<=30s: 55`, `<=60s: 35`, `>60s: 20`).

### 2.2 Parallel Multi-Source Providers (`lyric_online_providers.dart`)
- `LrclibLyricProvider`: `/api/get` with `±1s` duration probe + `/api/search` fuzzy fallback.
- `KuwoLyricProvider`: `search.kuwo.cn/r.s` + `m.kuwo.cn/newh5/singles/songinfoandlrc` with duration pre-ranking.
- `KugouLyricProvider`: `krcs.kugou.com/search` + `/download` Base64 UTF-8 decode with duration pre-ranking.
- `NeteaseLyricProvider`: `music.163.com/api/search/get/web` + `/api/song/lyric` with duration pre-ranking.
- `QqLyricProvider`: `c.y.qq.com/soso/fcgi-bin/client_search_cp` + `fcg_query_lyric_new.fcg` JSONP extraction.
- Each provider has independent 3–4s timeout and silent failure isolation (`Future.wait` with per-provider try/catch).

### 2.3 Orchestration & AudioService Integration (`lyric_match_engine.dart` + `audio_service.dart`)
- **Stage 0**: Audiobook check (skip online music search, keep explicit/local `.lrc` if present).
- **Stage 1**: Sibling local `.lrc` file detection for local audio files (UTF-8 first, fallback `gbk.decode` via `fast_gbk`).
- **Stage 2**: Persistent SQLite KV cache (`lyric_match_cache_v1:<key>`, short-circuit when score >= 80 and valid).
- **Stage 3**: Local user-installed Hiker lyric rule (`LyricPluginProvider`).
- **Stage 4**: Parallel 5-provider search -> score -> if top score < 60 and artist was present, run Pass 2 with title-only -> accept best candidate with score >= 60, sanitize ad lines, persist to cache.
- In `AudioService.playTrack`: guard async lyric updates with `request == _playRequest && _currentTrack?.id == cleanTrack.id` to eliminate track-skip race conditions.

## 3. In-App Manual Search, Switch & Local Import UI
- `DanmakuMatchSheet`: accessible from `PlayerSettingsSheets.showDanmakuSettings`, displays current match label/count, searches Dandanplay & Bilibili (including BV号), switches episode danmaku in one tap, or imports local `.xml`.
- `LyricMatchSheet`: accessible from `LyricStreamView` floating pill / empty state on `AudioStagePage`, shows active source label, provides `-0.5s / 重置 / +0.5s` offset controls, searches all online sources for candidate switching (showing source & confidence score), and imports local `.lrc` files.
