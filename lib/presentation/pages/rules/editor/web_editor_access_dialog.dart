import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/agent/hiker_legacy_52020_server.dart';
import '../../../../core/agent/local_agent_mcp_server.dart';
import '../../../../core/config/app_settings.dart';
import '../../sync/agent_bridge_subpage.dart';

/// 网页版海阔规则编辑器 (Web IDE) 访问地址与局域网说明弹窗
class WebEditorAccessDialog {
  WebEditorAccessDialog._();

  static Future<void> show(BuildContext context) async {
    final server = LocalAgentMcpServer.instance;
    if (server.allowLan) {
      await server.refreshLanIps();
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => const _WebEditorAccessAlert(),
    );
  }
}

class _WebEditorAccessAlert extends StatelessWidget {
  const _WebEditorAccessAlert();

  @override
  Widget build(BuildContext context) {
    final server = LocalAgentMcpServer.instance;
    final legacy52020 = HikerLegacy52020Server.instance;
    final settings = AppSettings.instance;
    final theme = Theme.of(context);
    final isRunning = server.isRunning;
    final plainUrl = server.webRuleEditorEndpoint;
    final authUrl = server.buildWebEditorUrl(token: settings.agentPairingToken);
    final legacyUrl = legacy52020.isRunning
        ? (legacy52020.allowLan && server.lanIps.isNotEmpty
            ? 'http://${server.lanIps.first}:${legacy52020.port}/ruleEdit'
            : legacy52020.localWebEditorUrl)
        : null;

    return AlertDialog(
      icon: Icon(Icons.language_rounded, color: theme.colorScheme.primary, size: 30),
      title: const Text('海阔网页版规则编辑器 (Web IDE)'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isRunning
                ? '可在桌面或同局域网浏览器中直接打开下方地址编写、试跑并保存海阔规则：'
                : '当前端侧 MCP / Web 服务尚未启动，请前往「端侧 AI MCP 服务」开启开关。',
            style: const TextStyle(fontSize: 13, height: 1.4),
          ),
          if (isRunning) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withAlpha(110),
                borderRadius: BorderRadius.circular(10),
              ),
              child: SelectableText(
                plainUrl,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              server.allowLan
                  ? '已开启局域网模式：18100 端口受 Bearer Token 保护，复制免密链接可自动填入配对令牌。'
                  : '当前仅监听本机 127.0.0.1；若需电脑跨设备访问手机端，请在 MCP 设置页开启局域网桥接。',
              style: TextStyle(fontSize: 11.5, color: theme.hintColor, height: 1.35),
            ),
            if (legacyUrl != null) ...[
              const SizedBox(height: 8),
              Text(
                legacy52020.allowLan
                    ? '海阔 52020 传统兼容端口已开放（免令牌，请仅在可信局域网使用）：$legacyUrl'
                    : '海阔 52020 本机兼容入口：$legacyUrl',
                style: TextStyle(
                  fontSize: 11.5,
                  color: legacy52020.allowLan ? theme.colorScheme.error : theme.hintColor,
                  height: 1.35,
                ),
              ),
            ],
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            final nav = Navigator.of(context);
            nav.pop();
            nav.push(MaterialPageRoute(builder: (_) => const AgentBridgeSubpage()));
          },
          child: const Text('MCP 与局域网设置'),
        ),
        if (isRunning) ...[
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: plainUrl));
              Navigator.of(context).pop();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('已复制网页编辑器地址')),
              );
            },
            child: const Text('复制地址'),
          ),
          if (server.allowLan && settings.agentPairingToken.isNotEmpty)
            FilledButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: authUrl));
                Navigator.of(context).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('已复制带配对令牌的免输直开链接')),
                );
              },
              child: const Text('复制免输令牌链接'),
            ),
        ],
        if (!isRunning)
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
      ],
    );
  }
}
