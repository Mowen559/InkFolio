# Proposal: Complete MCP Server Disable Switch & Full LAN Endpoint Address Resolution

## Why
1. `AgentServerLifecycle` currently always starts `LocalAgentMcpServer` whenever the app is in the foreground or playing media, with no user-facing master switch to completely turn off MCP mode and stop listening on any local port.
2. When LAN AI access is enabled, both `LocalAgentMcpServer.mcpEndpoint` and `AgentBridgeSubpage` render and copy a literal placeholder string `http://<本机局域网IP>:<port>/mcp` instead of resolving the device's actual LAN IPv4 address.

## What Changes
1. Add persistent `enableAgentMcpServer` master switch to `AppSettings` (persisted in SQLite `hk_vars`) and gate `AgentServerLifecycle.shouldKeepAlive` on it so turning off MCP immediately closes the socket and prevents startup on resume or media playback.
2. Add real LAN IPv4 interface discovery and smart private-subnet prioritization (`192.168.x.x` > `10.x.x.x` > `172.16-31.x.x`) to `LocalAgentMcpServer` (`refreshLanIps`, `lanIps`, `primaryLanIp`, `buildEndpointUrl`).
3. Update `AgentBridgeSubpage` with a top-level "启用本地 MCP 网关" toggle, real full LAN endpoint display & copy (with multi-NIC IP selector + refresh + copyable MCP JSON snippet with Bearer Token), and update `SyncPage` badge to reflect disabled state.
