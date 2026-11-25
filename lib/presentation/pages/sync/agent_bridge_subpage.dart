import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/agent/agent_models.dart';
import '../../../core/agent/local_agent_mcp_server.dart';
import '../../../core/config/app_settings.dart';

/// 轻量 AI 智能体与局域网接入设置子页面
class AgentBridgeSubpage extends StatefulWidget {
  const AgentBridgeSubpage({super.key});

  @override
  State<AgentBridgeSubpage> createState() => _AgentBridgeSubpageState();
}

class _AgentBridgeSubpageState extends State<AgentBridgeSubpage> {
  @override
  void initState() {
    super.initState();
    AppSettings.instance.addListener(_refresh);
    LocalAgentMcpServer.instance.addListener(_refresh);
  }

  @override
  void dispose() {
    AppSettings.instance.removeListener(_refresh);
    LocalAgentMcpServer.instance.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _copyText(String label, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制$label'), duration: const Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final allowLan = AppSettings.instance.enableLanAgentBridge;
    final token = AppSettings.instance.agentPairingToken;
    final server = LocalAgentMcpServer.instance;

    return Scaffold(
      appBar: AppBar(title: const Text('AI 助手与 MCP 网关')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildStatusCard(theme, server, allowLan),
          const SizedBox(height: 16),
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            child: SwitchListTile(
              title: const Text('允许局域网 AI 接入', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('关闭时仅监听 127.0.0.1 本机回环；开启后开放局域网并强制 Bearer Token 鉴权'),
              value: allowLan,
              onChanged: (val) => AppSettings.instance.setEnableLanAgentBridge(val),
            ),
          ),
          const SizedBox(height: 12),
          if (allowLan) _buildTokenCard(theme, token),
          const SizedBox(height: 16),
          _buildToolsSummaryCard(theme),
        ],
      ),
    );
  }

  Widget _buildStatusCard(ThemeData theme, LocalAgentMcpServer server, bool allowLan) {
    final running = server.isRunning;
    final endpoint = 'http://${allowLan ? "<本机局域网IP>" : "127.0.0.1"}:${server.port}/mcp';
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  running ? Icons.hub_rounded : Icons.pause_circle_outline,
                  color: running ? Colors.green : theme.hintColor,
                ),
                const SizedBox(width: 8),
                Text(
                  running ? '本地 MCP 服务运行中 (${server.bindAddress}:${server.port})' : 'MCP 服务待机中',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('协议端点: $endpoint', style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
            const SizedBox(height: 6),
            Text(
              '支持按需保活（前台或音视频播放期间活跃，退回普通后台自动释放端口）。',
              style: TextStyle(fontSize: 12, color: theme.hintColor),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => _copyText(' MCP 端点', endpoint),
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('复制端点'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTokenCard(ThemeData theme, String token) {
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('局域网配对令牌 (Bearer Token)', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            SelectableText(
              token.isEmpty ? '生成中...' : token,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: () => AppSettings.instance.regenerateAgentPairingToken(),
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('重置令牌'),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed: token.isEmpty ? null : () => _copyText('配对令牌', token),
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('复制令牌'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildToolsSummaryCard(ThemeData theme) {
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('已开放能力契约 (${AgentToolCatalog.tools.length} 个)', style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            for (final tool in AgentToolCatalog.tools)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(
                  '• ${tool.name}：${tool.description}',
                  style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurface.withAlpha(190)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
