# Hiker Sandbox Capability

## ADDED Requirements

### Requirement: Fault-Isolated and Chunked Rule Loading
`RuleDao.getAllRules` and `RuleDao.getRuleById` MUST isolate per-row deserialization or normalization failures so that one corrupted rule row NEVER hides existing healthy rules, and MUST recover rules exceeding Android SQLite `CursorWindow` size limits via metadata-first and `substr`-chunked column loading.

#### Scenario: One Corrupted Rule Row Does Not Blank Out Healthy Rules
- **WHEN** `hk_rules` contains one row whose `source_json` or field types fail parsing alongside valid rules
- **THEN** `RuleDao.getAllRules` MUST skip or isolate only the malformed row and still return all valid `HikerRule` records instead of rethrowing and emptying the UI list.

#### Scenario: Oversized Rule Row Exceeding CursorWindow Threshold Loads Intact
- **WHEN** reading `hk_rules` fails with any case-insensitive `CursorWindow`, `Cursor window allocation`, `SQLiteBlobTooBigException`, or `Row too big` error, including when a single rule row exceeds 2MB across `find_rule`, `pages`, and `source_json`
- **THEN** `RuleDao` MUST fall back to metadata-first plus `substr`-chunked large-column retrieval and reconstruct the full `HikerRule` so newly imported large rules remain visible on the Home, Sidebar, and Rules Manager pages.

### Requirement: Observable Rule Load Failure Feedback
`HomePage` and `RulesManagerPage` MUST NOT silently swallow `getAllRules` database read errors into an unannotated empty workspace when loading fails.

#### Scenario: Database Read Error Surfaces Diagnostic Hint Instead of Silent Empty Screen
- **WHEN** `AppDatabase.instance.getAllRules()` throws an unrecoverable exception during `_loadRulesAndInit` or `RulesManagerPage._loadRules`
- **THEN** the page surfaces a readable diagnostic error message instead of silently presenting a misleading empty-rule state.
