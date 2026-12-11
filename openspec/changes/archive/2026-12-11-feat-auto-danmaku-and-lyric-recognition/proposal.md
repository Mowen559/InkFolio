# Change: Auto Danmaku and Lyric Recognition & Loading Engine in Flutter

## Why
Currently `deepcloud-client` (Flutter) only has minimal stub-level danmaku and lyric loading compared to the desktop Electron client (`deepcloud-ui`):
1. **Danmaku recognition gaps & bugs**:
   - `DanmakuService` constructs the Weeblify mirror path as `/api/v2/...` instead of `/v2/...`, causing mirror requests to fail.
   - No local sibling `.xml` detection, no persistent match cache (with dirty generic-stem eviction), no 16MB MD5 file hash matching for local videos, no multi-candidate / episode-parameter Dandanplay lookup (breaking >200-episode series), and no zero-config Bilibili public WBI search + XML fallback.
   - `PlayerPage._loadDanmaku` passes raw `widget.title` instead of cleaned effective `seriesTitle` + `episodeTitle` + `detailExtra`, and users have no in-player UI to inspect match status, manually search/switch danmaku, or load a local `.xml` file.
2. **Lyric recognition gaps & race conditions**:
   - `AudioService._fetchOnlineLyricFallback` only probes `lrclib.net/api/get` without duration, without fuzzy search, without local sibling `.lrc` detection (UTF-8 / GBK), without multi-source parallel providers (Netease, Kugou, Kuwo, QQ, LRCLIB), without Levenshtein + duration-gating scoring, and without audiobook filtering (causing audiobooks to match unrelated songs).
   - Async lyric fetches lack a `_playRequest` guard, so skipping tracks rapidly can overwrite the new track's lyrics with a stale response.
   - `AudioStagePage` / `LyricStreamView` lacks quick access to inspect the lyric source, adjust lyric timing offset (`±0.5s`), manually search/switch candidate lyrics, or import local `.lrc` files.

## What Changes
- **Danmaku Auto-Recognition & Loading Pipeline**:
  - Add `lib/core/player/danmaku/danmaku_matcher_utils.dart` (title/episode cleaning, invalid-candidate filter, search candidate variants, local 16MB MD5 hashing, XML entity decoding).
  - Add `lib/core/player/danmaku/bilibili_danmaku_client.dart` (WBI key signing, BV direct resolution, public search, `pagelist` episode matching, `comment.bilibili.com/{cid}.xml` fetch with deflate/gzip decompression).
  - Add `lib/core/player/danmaku/danmaku_match_cache.dart` (SQLite KV persistent cache with generic-stem dirty-cache eviction + local sibling `.xml` auto-discovery).
  - Upgrade `DanmakuService` (fix Weeblify `/v2/...` path, add hash match `/v2/match`, multi-candidate & `episode`-param search, UI search APIs) and `DanmakuPluginProvider` (5-stage pipeline: direct/local XML -> persistent cache -> local Hiker plugin -> Dandanplay Hash/Search -> Bilibili public fallback).
  - Add `DanmakuMatchSheet` and wire into `PlayerPage` + `PlayerSettingsSheets` for status display, manual Dandanplay/Bilibili search, and local `.xml` loading.
- **Lyric Auto-Recognition & Loading Engine**:
  - Add `lib/core/player/lyrics/lyric_matcher_models.dart`, `lyric_matcher_cleaner.dart`, `lyric_online_providers.dart`, and `lyric_match_engine.dart`:
    - Audiobook guard (`isAudiobookTrack`) prevents mis-matching long spoken chapters against pop song lyric databases.
    - Local sibling `.lrc` auto-discovery (UTF-8 & GBK via `fast_gbk`) + persistent SQLite KV cache (short-circuit when score >= 80).
    - Local Hiker lyric plugin (`LyricPluginProvider`) + parallel multi-source online search (`LRCLIB`, `Kuwo`, `Kugou`, `Netease`, `QQ`) with duration-first pre-ranking, Levenshtein + duration-gating scoring, dual-pass title-only recall when best < 60, and ad/empty-shell filtering (`hasActualLyricContent` + `sanitizeLrcText`).
  - Upgrade `LrcParser` to handle `[offset:...]` tags and garbage-line sanitization.
  - Wire `LyricMatchEngine` into `AudioService` with `_playRequest` stale-response protection, and add `LyricMatchSheet` wired into `LyricStreamView` / `AudioStagePage` for source badge, offset adjustment, manual search/switch, and local `.lrc` import.

## Impact
- Affected specs: `auto-danmaku-and-lyric-recognition`
- All new files stay modular and well under the 500-line limit; existing baseline files (`audio_service.dart`, `audio_stage_page.dart`, `player_page.dart`) do not exceed their limits.
- Strictly preserves Iron Rule 4 (neutral media protocols & dynamic user plugin discovery, zero bundled rules).
