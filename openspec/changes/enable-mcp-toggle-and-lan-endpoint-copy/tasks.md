# Tasks

- [x] 1. Create and validate OpenSpec change `enable-mcp-toggle-and-lan-endpoint-copy`
- [x] 2. Add `enableAgentMcpServer` persistence in `AppSettings`, gate `AgentServerLifecycle`, and add real LAN IPv4 resolution in `LocalAgentMcpServer`
- [x] 3. Update `AgentBridgeSubpage` (master switch, live LAN IP display/selector, full URL & config copy) and `SyncPage` disabled badge
- [x] 4. Extend `agent_lifecycle_test.dart` and `local_mcp_server_test.dart`, and verify `flutter analyze`, `flutter test`, `openspec validate`, and `check:file-size`
