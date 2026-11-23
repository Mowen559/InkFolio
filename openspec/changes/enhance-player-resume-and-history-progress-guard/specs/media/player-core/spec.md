# Media Player Core Capability

## ADDED Requirements

### Requirement: Resume Playback Progress Guard
The playback engine and database repository MUST guard historical playback progress against premature zero-second or low-progress overwrite during startup, stream resolution, metadata buffering, and unaligned disposal.

#### Scenario: Guard Against Zero-Second and Premature Heartbeat Overwrite
- **WHEN** user resumes a media item with existing playback progress (e.g., 1800 seconds)
- **AND** the underlying engine reports initial position between 0 and 5 seconds while buffering or awaiting seek alignment
- **THEN** heartbeat history recording and teardown disposal MUST NOT overwrite the stored 1800 seconds progress with the premature engine position.

#### Scenario: Database-Level Same-Episode Progress Preservation
- **WHEN** incoming history progress for the same episode is significantly lower than existing database progress without an explicit reset flag
- **THEN** the database repository MUST preserve the existing high progress and ignore the regressional value.

#### Scenario: Episode-Isolated Variant Progress Query
- **WHEN** querying playback progress for a specific episode title
- **AND** the database contains history variants for the series but none matching the specified episode title
- **THEN** the query MUST return null and MUST NOT fall back to unrelated episode progress.
