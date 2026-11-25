# Proposal: Fix PiP-to-Fullscreen Playback Continuity & Add HikerView Package/Backup Archive Import

## Why

1. **PiP-to-Fullscreen playback restarts from 00:00 while progress bar appears intact**:
   - On Android, `media_kit_video`'s `AndroidVideoController.widListener()` executes `player.seek(Duration.zero)` whenever the video surface `wid` updates (e.g., during PiP ↔ Fullscreen transitions or orientation/surface re-attachment).
   - Meanwhile, `PlayerPage` initializes `_position` to the pre-restore position and `_PlayerPlaybackPart` suppresses backward position drops (`pos < _position - 5s`), causing the slider to stay at the expected timestamp while audio/video actually plays from the beginning.
   - Additionally, restoring from in-app PiP sets `_hasRenderedFirstFrame = false` (flashing the black loading overlay), drops `sourceUrl`/`seriesTitle`/playback UI state from `VideoPipSession`, uses default slide transition, and `Video(pauseUponEnteringBackgroundMode: true)` pauses playback when entering Android System PiP.

2. **Missing HikerView Mini-Program Package & Full Backup Archive Import Compatibility**:
   - Users migrating from HikerView (海阔视界) need native client-side import of:
     - Single mini-program packages (`*.hk小程序.zip`, `*.hkzip` containing `rule.json`, `require.json`, `libs.zip`, `data.zip`, `data2.zip`)
     - Collection packages (`*.hk合集.zip`, `*.hkpkg`)
     - Standalone rule files (`*.hiker`, `*.hiker..bin`, `*.json`, `*.txt`)
     - Full HikerView backup archives (`hikerV*.zip`, `*.zip`, `*.db` containing `hiker_*.db` SQLite database, `rules.zip`, `data.zip`, `data2.zip`, `libs.zip`, `shared_prefs.zip`) and DeepCloud PC backup bundles (`rules.json`, `user_data.json`, `shared_prefs/`, `hk_files/`).

## What Changes

1. **Seamless PiP ↔ Fullscreen Continuity**:
   - Introduce `PipRestoreGuard` (`lib/core/player/pip_restore_guard.dart`) to anchor playback position across In-App PiP restore and Android System PiP exit, detect unexpected `seek(0)` resets from the video surface layer, and immediately seek back to the continuous position without desynchronizing the progress bar.
   - Extend `VideoPipSession` to carry `sourceUrl`, `seriesTitle`, `lastPosition`, `bufferPosition`, `wasPlaying`, `fitMode`, `volume`, `danmakuOpacity`, and `danmakuFontSize`.
   - Eliminate the loading overlay flash on restored PiP sessions (`_hasRenderedFirstFrame = true`), use a smooth fade route transition when restoring `/player` from PiP, and disable `pauseUponEnteringBackgroundMode` on `Video` widgets so Android System PiP continues playing uninterrupted.

2. **HikerView Package & Backup Archive Importer**:
   - Add modular import pipeline under `lib/core/market/import/`:
     - `hiker_archive_models.dart`
     - `hiker_archive_extract_utils.dart` (zip-slip safe extraction, signature sniffing, nested zip unpacking, JSON/XML `shared_prefs` parsing)
     - `hiker_sqlite_backup_reader.dart` (read-only SQLite import for `articlelistrule`, `viewhistory`, `playerposhis`, `viewcollection`, `bigtext`)
     - `hiker_archive_import_service.dart` (unified detection & import of `.hkzip`, `.hkpkg`, `.hiker`, `.json`, `.txt`, `.db`, `hikerV*.zip`, DeepCloud JSON backup zips)
   - Add `HikerFileImportHelper` (`lib/presentation/pages/rules/hiker_file_import_helper.dart`) and surface file import triggers in `RuleImportDialog` and `SyncPage`.

## Impact

- Zero breaking schema or API changes; maintains zero bundled user rules (Iron Rule 4).
- All new files stay ≤ 350 lines; modified baseline files (`sync_page.dart`) remain strictly within baseline limits.
