# client-pip-and-hiker-archive-import Specification

## Purpose
TBD - created by archiving change fix-pip-restore-and-hiker-archive-import. Update Purpose after archive.

## Requirements

### Requirement: Seamless PiP-to-Fullscreen Playback Continuity
The client MUST preserve exact playback position, playing state, media identity, and visual smoothness when restoring from In-App PiP or exiting Android System PiP back to fullscreen `PlayerPage`.

#### Scenario: In-App PiP restores to fullscreen without restarting from 00:00
- **WHEN** a user plays a video past 00:05, enters In-App PiP, and expands back to fullscreen `PlayerPage`
- **THEN** `PlayerPage` displays live video immediately without flashing the loading overlay
- **AND** if the underlying Android video surface re-attachment triggers a `seek(Duration.zero)` reset, `PipRestoreGuard` detects the unexpected backward jump and immediately seeks back to the continuous position
- **AND** `VideoPipSession` preserves `sourceUrl`, `seriesTitle`, `lastPosition`, `bufferPosition`, `wasPlaying`, and player UI settings

#### Scenario: Android System PiP does not pause or reset playback on exit
- **WHEN** the video enters Android System PiP and later returns to fullscreen
- **THEN** the `Video` widget does not auto-pause on background lifecycle transition
- **AND** exiting System PiP arms `PipRestoreGuard` to recover from any surface-induced jump to `00:00`

### Requirement: HikerView Mini-Program Package Import
The client MUST import HikerView single mini-program packages (`*.hk小程序.zip`, `*.hkzip`), collection packages (`*.hk合集.zip`, `*.hkpkg`), and standalone rule files (`*.hiker`, `*.json`, `*.txt`).

#### Scenario: Importing a `.hkzip` / `.hk小程序.zip` mini-program package
- **WHEN** a user selects a `.hkzip` or `.hk小程序.zip` package containing `rule.json`, `require.json`, `libs.zip`, `data.zip`, and/or `data2.zip`
- **THEN** the rule is merged and saved to `AppDatabase`
- **AND** `libs.zip` is unpacked into `<sandbox>/libs/`, `data.zip` into `<sandbox>/data/<title>/` and `<sandbox>/rules/<title>/`, `data2.zip` into `<sandbox>/data2/<title>/`, and `require.json` into `<sandbox>/rules/<title>/require.json`

#### Scenario: Importing a `.hkpkg` / `.hk合集.zip` collection package
- **WHEN** a user selects a `.hkpkg` or `.hk合集.zip` archive containing multiple `.hkzip` packages or `.hiker`/`.json`/`.txt` rule files
- **THEN** all contained rules and their bundled assets are recursively imported and reported in the summary

### Requirement: HikerView Full Backup Zip Import
The client MUST import HikerView full backup archives (`hikerV*.zip` or `.zip`/`.db` containing `hiker_*.db` / `hiker.db`, `rules.zip`, `data.zip`, `data2.zip`, `libs.zip`, `shared_prefs.zip`) as well as DeepCloud PC JSON backup bundles.

#### Scenario: Importing a HikerView `hikerV*.zip` backup archive
- **WHEN** a user selects a HikerView backup zip containing `hiker_54.db`, `rules.zip`, `data.zip`, and `shared_prefs.zip`
- **THEN** rules from `articlelistrule` are merged into `hk_rules`, playback history from `viewhistory` (joined with `playerposhis`) is imported into `hk_history`, favorites from `viewcollection` are imported into `hk_favorites`, `rules.zip`/`data.zip`/`libs.zip` are safely unpacked into the sandbox files directory, and `shared_prefs` JSON/XML key-values are stored in `AppDatabase`

#### Scenario: Zip-slip protection rejects malicious archives
- **WHEN** an archive contains entry paths with `..` traversal or absolute paths
- **THEN** extraction aborts safely with an error and writes nothing outside the sandbox directory
