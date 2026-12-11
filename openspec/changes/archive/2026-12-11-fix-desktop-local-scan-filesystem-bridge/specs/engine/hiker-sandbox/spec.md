# Hiker Sandbox Capability

## ADDED Requirements

### Requirement: Desktop Android Storage Path Mapping and File Stat Bridge
On desktop platforms, `EngineFileSystemBridge` and `HikerJavaChaquopyShim` MUST map Android storage prefixes (`/storage/emulated/0`, `/sdcard`, `/mnt/sdcard`) to the host user home directory across `exists()`, `isDirectory()`, `isFile()`, `length()`, and `listFiles()`, returning forward-slash paths and skipping symlink junctions.

#### Scenario: Scanning Music Directory on Windows via java.io.File
- **WHEN** a rule script executes `new java.io.File('/storage/emulated/0/Music')` and calls `exists()`, `isDirectory()`, and `listFiles()` on Windows
- **THEN** the bridge resolves the path to the user's `Music` directory, returns `true` for `exists()` and `isDirectory()`, and returns file entries with forward-slash normalized paths and accurate file sizes without failing on protected junction links.

#### Scenario: Fallback from Download and Localized Folder Names on Desktop
- **WHEN** a rule script accesses `/storage/emulated/0/Download` or `/storage/emulated/0/音乐` and the literal folder is absent while `Downloads` or `Music` exists in the user home directory
- **THEN** the bridge resolves the path to `Downloads` or `Music` consistently for both stat checks and directory listing.

### Requirement: Subpage Title Priority and Variable-Dirty Cache Invalidation
When navigating into a subpage or detail frame, `HomePage` and `ActionPageNavExecutor` MUST prefer `item.extra['pageTitle']` (and dynamic `pageTitle` updates on the frame) over `item.title`. When popping back to a parent frame or the root home frame after persistent rule variables (`setItem` / `putMyVar`) changed in child execution, the host MUST invalidate stale rule cache and silently refresh the visible parent frame.

#### Scenario: Subpage Header Prefers extra.pageTitle
- **WHEN** a user taps a home card titled `本地音乐 · 已入库 0 首` with `extra.pageTitle` set to `本地音乐`
- **THEN** the subpage header displays `本地音乐` rather than the stale home card title.

#### Scenario: Parent Frame Refreshes After Child Modifies Rule Variables
- **WHEN** a user runs local music scanning inside a subpage (updating `setItem` counts) and navigates back to the parent or home frame
- **THEN** the host detects the variable write revision change, clears the stale rule cache, and refreshes the parent frame silently.
