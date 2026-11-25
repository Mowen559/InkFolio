## 1. Specification & Validation
- [x] 1.1 Author OpenSpec `proposal.md`, `design.md`, `specs/`, and `tasks.md`
- [x] 1.2 Run `openspec validate feat-auto-danmaku-and-lyric-recognition`

## 2. Flutter Auto Danmaku Recognition Pipeline
- [x] 2.1 Create `lib/core/player/danmaku/danmaku_matcher_utils.dart` (title/episode cleaning, invalid-candidate filter, variants, 16MB MD5 hash, XML unescape)
- [x] 2.2 Create `lib/core/player/danmaku/bilibili_danmaku_client.dart` (WBI signing, BV/search, pagelist episode match, deflate/gzip XML comment fetch)
- [x] 2.3 Create `lib/core/player/danmaku/danmaku_match_cache.dart` (SQLite KV persistent cache + dirty generic-stem eviction + local sibling `.xml` loader)
- [x] 2.4 Upgrade `lib/core/player/danmaku_service.dart` (fix Weeblify `/v2/` path, hash match, multi-candidate & `episode`-param lookup, UI search APIs, XML entity decode)
- [x] 2.5 Upgrade `lib/core/player/danmaku_plugin_provider.dart` to full 5-stage pipeline (local XML/direct -> cache -> local plugin -> Dandanplay Hash/Search -> Bilibili fallback)

## 3. Flutter Multi-Source Auto Lyric Engine
- [x] 3.1 Create `lib/core/player/lyrics/lyric_matcher_models.dart` (models, `isAudiobookTrack`, `sanitizeLrcText`)
- [x] 3.2 Create `lib/core/player/lyrics/lyric_matcher_cleaner.dart` (`cleanTrackMetadata`, `hasActualLyricContent`, Levenshtein, duration gating & `scoreLyricCandidate`)
- [x] 3.3 Create `lib/core/player/lyrics/lyric_online_providers.dart` (LRCLIB, Kuwo, Kugou, Netease, QQ parallel providers)
- [x] 3.4 Create `lib/core/player/lyrics/lyric_match_engine.dart` (local sibling `.lrc` UTF-8/GBK -> SQLite cache -> local Hiker plugin -> multi-source dual-pass search)
- [x] 3.5 Upgrade `lib/core/player/models/lrc_parser.dart` (`[offset:...]` tag support + sanitization) and wire `LyricMatchEngine` with `_playRequest` guard into `lib/core/player/audio_service.dart`

## 4. Interactive UI Integration
- [x] 4.1 Create `lib/presentation/pages/player/danmaku_match_sheet.dart` and wire into `player_page.dart`, `player_source_heal_part.dart`, `player_drawer_and_sheets_part.dart`, and `player_settings_sheets.dart`
- [x] 4.2 Create `lib/presentation/components/audio/lyric_match_sheet.dart` and wire into `lyric_stream_view.dart` and `audio_stage_page.dart` without exceeding file-size baselines

## 5. Tests & Verification
- [x] 5.1 Add comprehensive unit & widget tests in `test/auto_danmaku_and_lyric_test.dart`
- [x] 5.2 Run `flutter analyze`, `flutter test`, `openspec validate`, and `npm run check:file-size`
