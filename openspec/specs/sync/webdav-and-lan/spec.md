# WebDAV and LAN Sync Capability

## Purpose
This capability specifies bidirectional cross-device data backup, WebDAV remote snapshot synchronization, and local area network (LAN) P2P pairing and asset transfer.

## Requirements

### Requirement: WebDAV Snapshot Versioning
The synchronization manager MUST produce versioned, compressed snapshots containing rule configurations, history records, and user preferences for WebDAV storage.

#### Scenario: Remote Backup Push
- **WHEN** user initiates a cloud backup action
- **THEN** the client packages SQLite entity state into an encrypted JSON bundle and uploads it to the configured WebDAV endpoint with ISO 8601 timestamps.

### Requirement: Zero-Config LAN P2P Handoff
The client SHALL discover and connect to peer devices on the same local subnet using mDNS and WebSocket channels without requiring manual IP address input.

#### Scenario: Peer Discovery and Rule Transmission
- **WHEN** two SeaCloud/DeepCloud clients are open on the same local Wi-Fi network
- **THEN** devices automatically advertise their presence and permit one-click rule list transmission.
