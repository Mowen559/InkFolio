import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/agent/host_capability_catalog.dart';
import '../../../core/agent/mcp_prompt_catalog.dart';

/// 客户端 MCP 接入设置内的用户引导与一键复制常用 AI 指令卡
class McpQuickPromptsCard extends StatelessWidget {
  const McpQuickPromptsCard({super.key});

  void _copy(BuildContext context, String label, String text) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text('已复制「$label」'), duration: const Duration(seconds: 2)),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final extCount = HostCapabilityCatalog.listInstalledExternalUiBlocks().length;
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome_rounded, size: 18, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('快速上手与常用 AI 指令', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                ),
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text('跨包小组件 $extCount', style: const TextStyle(fontSize: 11)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '连接后服务端会自动向 AI 下发 instructions 与 4 个标准 MCP Prompts。也可直接复制下方指令发给 AI：',
              style: TextStyle(fontSize: 12, color: theme.hintColor),
            ),
            const SizedBox(height: 10),
            for (final card in McpPromptCatalog.userQuickCards)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: theme.colorScheme.surfaceContainerHighest.withAlpha(110),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(card['title'] ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                          const SizedBox(height: 2),
                          Text(card['desc'] ?? '', style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                        ],
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => _copy(context, card['title'] ?? '指令', card['prompt'] ?? ''),
                      icon: const Icon(Icons.copy_rounded, size: 15),
                      label: const Text('复制'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
