# WebDAV and LAN Sync Capability

## ADDED Requirements

### Requirement: Canonical Tombstone Entity Identification and Non-Duplicating Replay
`SyncTombstoneHelper.applyDeletes` and `applySnapshotTombstones` MUST extract `entity_id` before falling back to `id`, MUST NOT recursively wrap `hk_rules_<entityId>_<timestamp>` keys into new tombstones, and `SyncManager.pullFromWebDav` MUST notify the rule list listeners when pulled data updates rules.

#### Scenario: Snapshot Tombstones Containing Both Row Primary Key and Entity ID Do Not Nest
- **WHEN** `applySnapshotTombstones` processes rows exported by `exportAllTombstones` that contain both `id` (`hk_rules_<entityId>_<ts>`) and `entity_id` (`<entityId>`)
- **THEN** `applyDeletes` MUST resolve `<entityId>` as the target entity identifier and MUST NOT create nested `hk_rules_hk_rules_...` tombstones.

#### Scenario: Startup or Manual WebDAV Pull Notifies Rule UI After Merging Changes
- **WHEN** `SyncManager.pullFromWebDav` completes successfully and merges rule or snapshot changes
- **THEN** `RuleImportService.changeNotifier.notifyRuleChanged()` is triggered so the Home page, Sidebar, and Rules Manager stay synchronized with the database.
