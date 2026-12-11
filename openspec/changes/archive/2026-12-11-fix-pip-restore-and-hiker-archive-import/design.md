# Design: Seamless PiP Continuity & HikerView Archive Import

## 1. PiP-to-Fullscreen Seamless Continuity

### Failure Mechanism
- On Android, `AndroidVideoController.widListener()` in `media_kit_video` invokes `await player.seek(Duration.zero)` whenever `wid` changes on surface re-creation/resize.
- `PlayerPage` previously ignored engine `position` events where `pos.inSeconds < _position.inSeconds - 5`, masking the reset in the progress bar while playback continued from `00:00`.
- Restoring an existing `VideoPipSession` also reset `_hasRenderedFirstFrame = false`, flashing `_buildLoadingStage()` over live video.

### Architecture
- **`PipRestoreGuard` (`lib/core/player/pip_restore_guard.dart`)**:
  - Tracks an active continuity anchor (`anchorPosition`, `wasPlaying`, `armedAt`, `lastSeekSentAt`, `correctionCount`).
  - `arm(position, {wasPlaying})` activates a 6-second continuity window whenever:
    1. `PlayerPage` initializes with `widget.restoredSession != null`, or
    2. `PlayerPage` transitions out of Android System PiP (`_inSystemPip: true -> false`).
  - `evaluatePosition(enginePos, {now, currentUiPos, isUserSeeking, isResumePending, isResolvingSource})`:
    - Returns a `PipPositionDecision` (`accept`, `ignoreTransient`, or `recoverSeek(target)`).
    - While armed: if `enginePos` matches `>= target - 2s`, disarms and accepts; if `enginePos < target - 3s` (e.g. `0s..2s` from `widListener`), issues `recoverSeek(expectedTarget)` with 550ms cooldown up to 4 retries.
    - When disarmed (steady-state playback): if `!isUserSeeking && !isResumePending && !isResolvingSource && currentUiPos > 5s && enginePos <= 3s`, detects an unexpected surface-induced reset to zero and issues `recoverSeek(currentUiPos)` (bounded retries) instead of permanently freezing the progress bar.
- **`VideoPipSession` & `PlayerPage` & `GlobalVideoPipOverlay`**:
  - Preserve full playback context (`sourceUrl`, `seriesTitle`, `lastPosition`, `bufferPosition`, `wasPlaying`, `fitMode`, `volume`, `danmakuOpacity`, `danmakuFontSize`).
  - Set `_hasRenderedFirstFrame = true` immediately on `restoredSession != null`.
  - Schedule a short post-mount check (350ms) to verify `_player.state.position` hasn't dropped near zero and ensure play/pause continuity.
  - Set `pauseUponEnteringBackgroundMode: false` on `Video(...)` in `PlayerPage` and `GlobalVideoPipOverlay` so System PiP never pauses on background transition.
  - Use a 180ms `FadeTransition` `PageRouteBuilder` in `main.dart` when `restoredSession != null`.

## 2. HikerView Mini-Program Package & Backup Archive Importer

### Supported Formats & Detection Order
Using file magic bytes first (`PK\x03\x04` = ZIP, `SQLite format 3` = SQLite) with filename fallback:

1. **Plain Text / JSON / `.hiker` Rule File** (non-ZIP, non-SQLite):
   - UTF-8 decode (strip BOM), pass to `RuleImportService.instance.parseAndImport(...)`.
2. **Standalone SQLite Database (`*.db` / `SQLite format 3`)**:
   - Read-only open via `sqflite` (`AppDatabase.ensureFfiInitialized()`).
   - Import `articlelistrule` → `HikerRule` (merged via `RuleMergeStrategy`), `playerposhis` + `viewhistory` → `hk_history`, `viewcollection` → `hk_favorites`, `bigtext`/`bigtextdo` → `AppDatabase.putVar`.
3. **ZIP Archive (`*.hkzip`, `*.hkpkg`, `*.zip`, `*.hiker` with ZIP header)**:
   - Safe extraction via `package:archive` with zip-slip validation (`..`, absolute paths, NUL bytes rejected) and entry/size ceilings.
   - **Branch A — Full HikerView Backup (`*.db` found, e.g. `hikerV*.zip`)**:
     - Import SQLite DB (`hiker_*.db` / `hiker.db`).
     - Unpack nested `rules.zip` → `<sandbox>/rules/`, `data.zip` → `<sandbox>/data/`, `data2.zip` → `<sandbox>/data2/`, `libs.zip` → `<sandbox>/libs/`.
     - Copy direct `rules/`, `data/`, `data2/`, `libs/`, `hk_files/` trees & loose `.js`/`rule_template.json` into `<sandbox>/rules/`.
     - Unpack `shared_prefs.zip` or `shared_prefs/` and import `.json` and Android `.xml` preferences into `AppDatabase.putVar`.
   - **Branch B — Single Mini-Program Package (`rule.json` found, e.g. `*.hk小程序.zip` / `*.hkzip`)**:
     - Parse `rule.json` → `HikerRule` & merge into DB.
     - Copy `require.json` → `<sandbox>/rules/<title>/require.json` and `<sandbox>/data/<title>/require.json`.
     - Unpack `libs.zip` → `<sandbox>/libs/`.
     - Unpack `data.zip` → `<sandbox>/data/<title>/` and `<sandbox>/rules/<title>/`.
     - Unpack `data2.zip` → `<sandbox>/data2/<title>/`.
   - **Branch C — Collection Package (`*.hk合集.zip` / `*.hkpkg` or nested rule archives/files)**:
     - Recursively import contained `.hkzip`/`.zip` mini-program packages and `.hiker`/`.json`/`.txt` rule files plus shared assets.
   - **Branch D — DeepCloud JSON Backup Bundle (`rules.json` + optional `user_data.json` + `shared_prefs/` + `hk_files/`)**:
     - Import rules, history, favorites, shared prefs, and sandbox assets.

### Sandbox Target Resolution
- Uses `EngineFileSystemBridge.persistentRootDirectory` (fallback `getApplicationSupportDirectory()/deepcloud_hiker_files`) so all unpacked `hiker://files/rules/...`, `hiker://files/data/...`, and `hiker://files/libs/...` assets are immediately visible to the JS sandbox.

### UI Integration
- Use `FilePicker.platform.pickFiles(type: FileType.any)` so Android SAF allows selecting `.hiker`, `.hkzip`, `.hkpkg`, `.zip`, `.db`, `.json`, `.txt`.
- Expose import trigger in `RuleImportDialog` (accessible from `RulesManagerPage`) and `SyncPage` (keeping `sync_page.dart` within its 586-line baseline).
