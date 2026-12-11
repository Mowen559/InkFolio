# agent-mcp-control Specification

## Purpose
TBD - created by archiving change enable-mcp-toggle-and-lan-endpoint-copy. Update Purpose after archive.

## Requirements

### Requirement: Complete MCP Mode Disable Toggle
The client MUST allow users to completely disable the local MCP server mode, releasing any bound port immediately and preventing automatic startup until re-enabled.

#### Scenario: Disabling MCP stops server and prevents restart on foreground or playback
- **WHEN** the user switches off "启用本地 MCP 网关" in `AgentBridgeSubpage`
- **THEN** `AppSettings.enableAgentMcpServer` persists `false`
- **AND** `LocalAgentMcpServer` stops immediately (`isRunning == false`)
- **AND** subsequent app foreground resumes or media playback activity do NOT restart the MCP server while disabled

### Requirement: Full LAN Endpoint Address Display and Copy
When LAN AI access is enabled, the client MUST resolve the device's real LAN IPv4 address and copy the complete reachable URL instead of a placeholder string.

#### Scenario: Copying MCP endpoint in LAN mode produces full IPv4 URL
- **WHEN** LAN AI access is enabled and the device has an active LAN IPv4 address (e.g. `192.168.1.25`)
- **THEN** `LocalAgentMcpServer.mcpEndpoint` and `AgentBridgeSubpage` display and copy `http://192.168.1.25:<port>/mcp`
- **AND** the endpoint string MUST NOT contain `<本机局域网IP>`
- **AND** if multiple LAN IPv4 interfaces exist, `192.168.x.x` is preferred over link-local/virtual addresses and the user can switch among detected IPs
