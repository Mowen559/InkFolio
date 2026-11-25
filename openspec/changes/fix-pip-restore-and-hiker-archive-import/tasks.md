# Tasks

- [x] 1. Author and validate OpenSpec change `fix-pip-restore-and-hiker-archive-import`
- [x] 2. Implement `PipRestoreGuard` and upgrade `VideoPipSession`, `GlobalVideoPipOverlay`, `PlayerPage`, `_PlayerPlaybackPart`, `_PlayerDrawerAndSheetsPart`, and `main.dart` for seamless PiP ↔ Fullscreen continuity
- [x] 3. Implement modular HikerView archive & mini-program package importer (`hiker_archive_models.dart`, `hiker_archive_extract_utils.dart`, `hiker_sqlite_backup_reader.dart`, `hiker_archive_import_service.dart`)
- [x] 4. Add `HikerFileImportHelper` and wire file import entries into `RuleImportDialog` and `SyncPage` (keeping `sync_page.dart` within baseline)
- [x] 5. Add unit tests for `PipRestoreGuard` and `HikerArchiveImportService` (`.hkzip`, `.hkpkg`, `.hiker`, `hikerV*.zip` with SQLite + nested zips + zip-slip guard)
- [x] 6. Run `flutter test`, `flutter analyze`, `openspec validate`, and `check-file-size`
