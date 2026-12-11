# Design: MCP Master Switch & Full LAN Endpoint Resolution

## 1. Master Toggle Architecture
- `AppSettings.keyEnableAgentMcpServer = '__setting_enable_agent_mcp_server__'` (default `true` for backward compatibility).
- `AppSettings.setEnableAgentMcpServer(bool enabled)` persists `'1'` / `'0'` to SQLite and calls `notifyListeners()`.
- `AgentServerLifecycle.shouldKeepAlive` becomes:
  `settings.enableAgentMcpServer && (_isForeground || (isMediaPlayingProvider?.call() ?? false))`.
- Disabling triggers `_onSettingsChanged()` -> `syncServerState()` -> `await server.stop()`, closing the bound `HttpServer` socket immediately. Re-enabling starts the server cleanly with current LAN/token settings.

## 2. Full LAN IPv4 Resolution
- `LocalAgentMcpServer.refreshLanIps()` queries `NetworkInterface.list(includeLoopback: false, type: InternetAddressType.IPv4)` and sorts candidates via pure helper `LocalAgentMcpServer.rankLanIps(List<String>)`:
  1. `192.168.*` (most common home/office Wi-Fi & LAN)
  2. `10.*` (enterprise/hotspot LAN)
  3. `172.16.*`–`172.31.*` (RFC1918 private LAN)
  4. Other non-loopback, non-link-local (`169.254.*`) IPv4 addresses
- `buildEndpointUrl({String? lanIp})` outputs `http://<selectedOrPrimaryLanIp>:<port>/mcp` in LAN mode and `http://127.0.0.1:<port>/mcp` in local mode, eliminating `<本机局域网IP>` placeholders.
- `AgentBridgeSubpage` displays detected LAN IPs (with manual selection chips if multiple NICs exist + refresh button), copies the exact full LAN URL on tap, and provides a one-tap "复制完整配置" (JSON with full LAN URL + `Authorization: Bearer <token>`).
