import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/agent/agent_models.dart';
import '../../../core/agent/hiker_legacy_52020_server.dart';
import '../../../core/agent/local_agent_mcp_server.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/guide/feature_guide_anchor_registry.dart';
import 'agent_keepalive_card.dart';
import 'mcp_quick_prompts_card.dart';

/// 轻量 AI 智能体与局域网 MCP 接入设置子页面
class AgentBridgeSubpage extends StatefulWidget {
  const AgentBridgeSubpage({super.key});

  @override
  State<AgentBridgeSubpage> createState() => _AgentBridgeSubpageState();
}

class _AgentBridgeSubpageState extends State<AgentBridgeSubpage> {
  String? _selectedLanIp;
  bool _refreshingIp = false;

  @override
  void initState() {
    super.initState();
    AppSettings.instance.addListener(_refresh);
    LocalAgentMcpServer.instance.addListener(_refresh);
    unawaited(_refreshLanIps());
  }

  @override
  void dispose() {
    AppSettings.instance.removeListener(_refresh);
    LocalAgentMcpServer.instance.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    final ips = LocalAgentMcpServer.instance.lanIps;
    if (_selectedLanIp != null && !ips.contains(_selectedLanIp)) {
      _selectedLanIp = ips.isNotEmpty ? ips.first : null;
    }
    setState(() {});
  }

  Future<void> _refreshLanIps() async {
    if (_refreshingIp) return;
    if (mounted) setState(() => _refreshingIp = true);
    try {
      final ips = await LocalAgentMcpServer.instance.refreshLanIps();
      if (mounted) {
        setState(() {
          if (_selectedLanIp == null || !ips.contains(_selectedLanIp)) {
            _selectedLanIp = ips.isNotEmpty ? ips.first : null;
          }
        });
      }
    } finally {
      if (mounted) setState(() => _refreshingIp = false);
    }
  }

  Future<void> _copyText(String label, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text('已复制$label：$text'),
          duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _copyMcpJsonConfig(String endpoint, String token) async {
    final config = const JsonEncoder.withIndent('  ').convert({
      'mcpServers': {
        'mohaiyunji': {
          'url': endpoint,
          if (token.isNotEmpty) 'headers': {'Authorization': 'Bearer $token'},
        },
      },
    });
    await Clipboard.setData(ClipboardData(text: config));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('已复制完整 MCP JSON 配置（含局域网地址与 Bearer Token）'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mcpEnabled = AppSettings.instance.enableAgentMcpServer;
    final allowLan = AppSettings.instance.enableLanAgentBridge;
    final enable52020 = AppSettings.instance.enableHiker52020Server;
    final token = AppSettings.instance.agentPairingToken;
    final server = LocalAgentMcpServer.instance;
    final legacyServer = HikerLegacy52020Server.instance;

    return Scaffold(
      appBar: AppBar(title: const Text('AI 助手与 MCP 网关')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FeatureGuideAnchor(
            anchorId: FeatureGuideAnchors.agentMcpEnabled,
            child: Card(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
              child: SwitchListTile(
                title: const Text('启用本地 MCP 模式',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text('关闭后立即停用 MCP 服务并释放所有监听端口；需要外部 AI 接入时再开启'),
                value: mcpEnabled,
                onChanged: (val) =>
                    AppSettings.instance.setEnableAgentMcpServer(val),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _buildStatusCard(theme, server,
              mcpEnabled: mcpEnabled, allowLan: allowLan, token: token),
          if (mcpEnabled) ...[
            const SizedBox(height: 12),
            const AgentKeepaliveCard(),
            const SizedBox(height: 12),
            FeatureGuideAnchor(
              anchorId: FeatureGuideAnchors.agentMcpAllowLan,
              child: Card(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                child: SwitchListTile(
                  title: const Text('允许局域网 AI 接入',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: const Text(
                      '关闭时仅监听 127.0.0.1 本机回环；开启后开放局域网并强制 Bearer Token 鉴权'),
                  value: allowLan,
                  onChanged: (val) async {
                    await AppSettings.instance.setEnableLanAgentBridge(val);
                    if (val) await _refreshLanIps();
                  },
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
              child: SwitchListTile(
                title: const Text('启用 52020 传统兼容端口',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(
                  allowLan
                      ? '开启后同时开放 52020 免令牌传统协议（支持 Web IDE、.js 插件读写与旧工具），请仅在可信局域网使用'
                      : '仅监听 127.0.0.1:52020，兼容本机传统脚本工具与浏览器直接访问 /ruleEdit',
                ),
                value: enable52020,
                onChanged: (val) =>
                    AppSettings.instance.setEnableHiker52020Server(val),
              ),
            ),
            if (enable52020) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        '52020 兼容入口: http://${(allowLan && server.primaryLanIp != null) ? server.primaryLanIp : '127.0.0.1'}:${legacyServer.isRunning ? legacyServer.port : HikerLegacy52020Server.defaultPort}/ruleEdit',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                          color: allowLan
                              ? theme.colorScheme.error
                              : theme.colorScheme.primary,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => _copyText(
                        '52020 Web 编辑器地址',
                        'http://${(allowLan && server.primaryLanIp != null) ? server.primaryLanIp : '127.0.0.1'}:${legacyServer.isRunning ? legacyServer.port : HikerLegacy52020Server.defaultPort}/ruleEdit',
                      ),
                      icon: const Icon(Icons.copy, size: 15),
                      label: const Text('复制'),
                    ),
                  ],
                ),
              ),
            ],
            if (allowLan) ...[
              const SizedBox(height: 12),
              _buildTokenCard(theme, token),
            ],
          ],
          const SizedBox(height: 16),
          const McpQuickPromptsCard(),
          const SizedBox(height: 16),
          _buildToolsSummaryCard(theme),
        ],
      ),
    );
  }

  Widget _buildStatusCard(
    ThemeData theme,
    LocalAgentMcpServer server, {
    required bool mcpEnabled,
    required bool allowLan,
    required String token,
  }) {
    if (!mcpEnabled) {
      return Card(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(Icons.power_settings_new_rounded, color: theme.hintColor),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('MCP 模式已完全关闭',
                        style: TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 15)),
                    const SizedBox(height: 4),
                    Text(
                      '当前未启动本地或局域网监听端口，不占用后台网络资源。',
                      style: TextStyle(fontSize: 12, color: theme.hintColor),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    final running = server.isRunning;
    final lanIps = server.lanIps;
    final activeLanIp =
        (_selectedLanIp != null && lanIps.contains(_selectedLanIp))
            ? _selectedLanIp
            : server.primaryLanIp;
    final hasLanIp = activeLanIp != null && activeLanIp.isNotEmpty;
    final endpoint =
        server.buildEndpointUrl(lanIp: activeLanIp, allowLanOverride: allowLan);
    final webEditorUrl = server.buildWebEditorUrl(
        lanIp: activeLanIp, allowLanOverride: allowLan);
    final webEditorTokenUrl = server.buildWebEditorUrl(
      lanIp: activeLanIp,
      allowLanOverride: allowLan,
      token: token,
    );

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
                Expanded(
                  child: Text(
                    running
                        ? '本地 MCP 服务运行中 (${server.bindAddress}:${server.port})'
                        : 'MCP 服务待机中',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                ),
                if (allowLan)
                  IconButton(
                    icon: _refreshingIp
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded, size: 18),
                    tooltip: '重新检测局域网 IP',
                    onPressed: _refreshingIp ? null : _refreshLanIps,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            SelectableText(
              '协议端点: $endpoint',
              style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            SelectableText(
              '网页规则编辑器: $webEditorUrl',
              style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  color: theme.colorScheme.primary),
            ),
            if (allowLan && !hasLanIp) ...[
              const SizedBox(height: 6),
              Text(
                '暂未检测到局域网 IPv4（请确认已连接 Wi-Fi 或同一局域网后点击右上角刷新）。',
                style: TextStyle(fontSize: 12, color: Colors.orange.shade800),
              ),
            ],
            if (allowLan && lanIps.length > 1) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: lanIps.map((ip) {
                  final selected = ip == activeLanIp;
                  return ChoiceChip(
                    label: Text(ip,
                        style: const TextStyle(
                            fontFamily: 'monospace', fontSize: 11.5)),
                    selected: selected,
                    onSelected: (_) => setState(() => _selectedLanIp = ip),
                  );
                }).toList(),
              ),
            ],
            const SizedBox(height: 6),
            Text(
              AppSettings.instance.enableAgentMcpBackgroundKeepAlive
                  ? '已开启后台保活：切出后台仍持续监听端口（Android 同步启用前台保活通知与防休眠锁）。'
                  : '按需保活模式：前台或音视频播放期间活跃，退回普通后台自动释放端口以省电。',
              style: TextStyle(fontSize: 12, color: theme.hintColor),
            ),
            const SizedBox(height: 10),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 6,
              children: [
                OutlinedButton.icon(
                  onPressed: (allowLan && !hasLanIp)
                      ? null
                      : () => _copyText('网页规则编辑器链接',
                          allowLan ? webEditorTokenUrl : webEditorUrl),
                  icon: const Icon(Icons.language_rounded, size: 16),
                  label: const Text('复制 Web IDE'),
                ),
                FeatureGuideAnchor(
                  anchorId: FeatureGuideAnchors.agentMcpCopyConfig,
                  child: OutlinedButton.icon(
                    onPressed: (allowLan && !hasLanIp)
                        ? null
                        : () =>
                            _copyMcpJsonConfig(endpoint, allowLan ? token : ''),
                    icon: const Icon(Icons.code_rounded, size: 16),
                    label: const Text('复制 MCP 配置'),
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: (allowLan && !hasLanIp)
                      ? null
                      : () => _copyText(
                          allowLan ? '局域网 MCP 端点' : '本机 MCP 端点', endpoint),
                  icon: const Icon(Icons.copy, size: 16),
                  label: Text(allowLan ? '复制局域网地址' : '复制端点'),
                ),
              ],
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
            const Text('局域网配对令牌 (Bearer Token)',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            SelectableText(
              token.isEmpty ? '生成中...' : token,
              style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 16,
                  fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: () =>
                      AppSettings.instance.regenerateAgentPairingToken(),
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('重置令牌'),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed:
                      token.isEmpty ? null : () => _copyText('配对令牌', token),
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
            Text('已开放能力契约 (${AgentToolCatalog.tools.length} 个)',
                style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text(
              '传统开发兼容接口（同走上方令牌鉴权）：/getAllRuleTitles、/getRuleContent、/getColTypes、/checkRuleExist、/saveRule',
              style: TextStyle(fontSize: 11, color: theme.colorScheme.primary),
            ),
            const SizedBox(height: 8),
            for (final tool in AgentToolCatalog.tools)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(
                  '• ${tool.name}：${tool.description}',
                  style: TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.onSurface.withAlpha(190)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
