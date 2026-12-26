import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/agent/local_agent_mcp_server.dart';
import '../../../../core/dsl/dsl_lan_preview_handler.dart';
import '../../../../domain/dsl/deep_page_models.dart';
import '../../../../domain/models/rule.dart';
import '../../../dsl/dsl_preview_page.dart';
import '../../../dsl/dsl_studio_preview_page.dart';
import '../../sync/agent_bridge_subpage.dart';

class _DeepAppMeta {
  final String versionLabel;
  final int pageCount;
  final int pipelineCount;

  const _DeepAppMeta({
    required this.versionLabel,
    required this.pageCount,
    required this.pipelineCount,
  });

  factory _DeepAppMeta.parse(String? rawJson) {
    try {
      final decoded = jsonDecode(rawJson ?? '');
      if (decoded is Map) {
        final rawVer = (decoded['dslVersion'] ?? decoded['version'] ?? '1').toString().trim();
        final ver = rawVer.toLowerCase().startsWith('v') ? rawVer : 'v$rawVer';
        final pages = decoded['pages'] is Map ? (decoded['pages'] as Map).length : 0;
        final pipes = decoded['pipelines'] is Map ? (decoded['pipelines'] as Map).length : 0;
        return _DeepAppMeta(versionLabel: 'DSL $ver', pageCount: pages, pipelineCount: pipes);
      }
    } catch (_) {}
    return const _DeepAppMeta(versionLabel: 'DeepPage DSL', pageCount: 0, pipelineCount: 0);
  }
}

/// 墨海原生规则（DeepPage DSL v1/v2）引导卡片与 MCP 协同弹窗
///
/// 防止将声明式 `DeepApp` 误导入旧版海阔 JS 表单造成结构破坏，
/// 同时提供规则摘要、MCP 实时状态联动、AI 提示词一键复制及真机沙箱预览。
class DeepAppStudioGuideDialog extends StatelessWidget {
  final HikerRule rule;
  final VoidCallback? onOpenShareSheet;
  final VoidCallback? onOpenPreviewPage;

  const DeepAppStudioGuideDialog({
    super.key,
    required this.rule,
    this.onOpenShareSheet,
    this.onOpenPreviewPage,
  });

  static Future<void> show(
    BuildContext context, {
    required HikerRule rule,
    VoidCallback? onOpenShareSheet,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => DeepAppStudioGuideDialog(rule: rule, onOpenShareSheet: onOpenShareSheet),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final meta = _DeepAppMeta.parse(rule.sourceJson);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildHeader(theme, scheme, meta),
                const SizedBox(height: 14),
                Text(
                  '墨海原生规则采用声明式组件与数据管道构建，避免导入旧版脚本表单破坏结构。您可直接点击「端内编辑与预览」在客户端实时修改诊断并热预览，或通过桌面工作台（/dsl-studio）与端侧 MCP 协同编辑：',
                  style: TextStyle(fontSize: 13, height: 1.5, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                _buildMcpCard(context, theme, scheme),
                const SizedBox(height: 16),
                _buildActions(context, scheme),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme, ColorScheme scheme, _DeepAppMeta meta) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: scheme.primaryContainer.withAlpha(150),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(Icons.auto_awesome_mosaic_outlined, color: scheme.primary, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '墨海原生规则：${rule.title}',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  _MetaChip(label: meta.versionLabel, color: scheme.primary),
                  if (meta.pageCount > 0) _MetaChip(label: '${meta.pageCount} 个页面', color: scheme.secondary),
                  if (meta.pipelineCount > 0) _MetaChip(label: '${meta.pipelineCount} 条管道', color: scheme.tertiary),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMcpCard(BuildContext context, ThemeData theme, ColorScheme scheme) {
    final server = LocalAgentMcpServer.instance;
    return ListenableBuilder(
      listenable: server,
      builder: (context, _) {
        final running = server.isRunning;
        final endpoint = server.mcpEndpoint;
        final statusColor = running ? Colors.green.shade600 : scheme.outline;
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withAlpha(110),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: scheme.outlineVariant.withAlpha(110)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.circle, size: 9, color: statusColor),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      running ? '端侧 MCP 已就绪 · 支持 AI 直接改稿' : '端侧 MCP 未启动 · 开启后可用 AI 改稿',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurface),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      final nav = Navigator.of(context);
                      nav.pop();
                      nav.push(MaterialPageRoute(builder: (_) => const AgentBridgeSubpage()));
                    },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(running ? 'MCP 设置' : '去开启', style: const TextStyle(fontSize: 12)),
                  ),
                ],
              ),
              if (running) ...[
                const SizedBox(height: 4),
                Text(
                  '端点：$endpoint',
                  style: TextStyle(fontSize: 11.5, fontFamily: 'monospace', color: scheme.onSurfaceVariant),
                ),
              ],
              const SizedBox(height: 8),
              const Text(
                '支持工具：get_rule · patch_rule_draft · validate_rule · test_rule_draft · save_rule · preview_deep_app · list_host_capabilities',
                style: TextStyle(fontSize: 11, height: 1.4),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _copyAiPrompt(context, endpoint, running),
                    icon: const Icon(Icons.auto_fix_high_outlined, size: 15),
                    label: const Text('复制 AI 修改指令', style: TextStyle(fontSize: 12)),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                  if (running)
                    OutlinedButton.icon(
                      onPressed: () => _copyText(context, endpoint, '已复制 MCP 地址'),
                      icon: const Icon(Icons.link_rounded, size: 15),
                      label: const Text('复制 MCP 地址', style: TextStyle(fontSize: 12)),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildActions(BuildContext context, ColorScheme scheme) {
    return Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              TextButton(
                onPressed: () {
                  final messenger = ScaffoldMessenger.maybeOf(context);
                  Navigator.of(context).pop();
                  Clipboard.setData(ClipboardData(text: _formatSourceJson(rule.sourceJson)));
                  messenger?.showSnackBar(const SnackBar(content: Text('已复制 DeepApp 完整 JSON')));
                },
                child: const Text('复制 JSON'),
              ),
              if (onOpenShareSheet != null)
                TextButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    onOpenShareSheet!();
                  },
                  child: const Text('分享 / 导出'),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton(
              onPressed: () {
                final nav = Navigator.of(context);
                nav.pop();
                nav.push(
                  MaterialPageRoute(
                    builder: (_) => DslStudioPreviewPage(
                      title: rule.title,
                      initialJson: rule.sourceJson ?? '{}',
                    ),
                  ),
                );
              },
              child: const Text('端内编辑与预览'),
            ),
            FilledButton.tonal(
              onPressed: () {
                final nav = Navigator.of(context);
                final messenger = ScaffoldMessenger.maybeOf(context);
                nav.pop();
                if (onOpenPreviewPage != null) {
                  onOpenPreviewPage!();
                } else {
                  _openSandboxPreviewWith(nav, messenger, rule);
                }
              },
              child: const Text('真机预览'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              style: FilledButton.styleFrom(backgroundColor: scheme.primary),
              child: const Text('知道了'),
            ),
          ],
        ),
      ],
    );
  }

  void _copyAiPrompt(BuildContext context, String endpoint, bool running) {
    final statusNote = running ? '已启动（MCP 端点：$endpoint）' : '请先在客户端开启 18100 端侧 MCP 服务';
    final prompt = [
      '请通过 DeepCloud 端侧 MCP 工具修改墨海原生规则「${rule.title}」（id: ${rule.id}）。',
      '连接状态：$statusNote',
      '推荐步骤：1) get_rule(id="${rule.id}") 读取当前 JSON；2) patch_rule_draft 原子修订；3) validate_rule + test_rule_draft 校验试跑；4) preview_deep_app 热预览确认后 save_rule 保存。',
    ].join('\n');
    _copyText(context, prompt, '已复制 AI 修改指令（含规则 ID 与 MCP 步骤）');
  }

  static void _copyText(BuildContext context, String text, String toast) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(toast)));
  }

  static void _openSandboxPreview(BuildContext context, HikerRule rule) {
    _openSandboxPreviewWith(Navigator.of(context), ScaffoldMessenger.maybeOf(context), rule);
  }

  static void _openSandboxPreviewWith(NavigatorState nav, ScaffoldMessengerState? messenger, HikerRule rule) {
    final raw = rule.sourceJson?.trim() ?? '';
    if (raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && DeepAppPackage.isValidJson(Map<String, dynamic>.from(decoded))) {
        final pkgJson = Map<String, dynamic>.from(decoded);
        final pkg = DeepAppPackage.fromJson(pkgJson);
        DslLanPreviewHandler.latestSession.value = DslLanPreviewSession(
          package: pkg,
          rawPackageJson: pkgJson,
          packageHash: pkgJson.hashCode.toRadixString(16),
          senderName: '本地沙箱预览',
          receivedAtMs: DateTime.now().millisecondsSinceEpoch,
        );
        nav.push(MaterialPageRoute(builder: (_) => const DslSandboxPreviewPage()));
        return;
      }
    } catch (_) {}
    messenger?.showSnackBar(const SnackBar(content: Text('未能解析有效的 DeepApp JSON 载荷')));
  }

  static String _formatSourceJson(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '{}';
    try {
      return const JsonEncoder.withIndent('  ').convert(jsonDecode(raw));
    } catch (_) {
      return raw;
    }
  }
}

class _MetaChip extends StatelessWidget {
  final String label;
  final Color color;

  const _MetaChip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withAlpha(24),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color)),
    );
  }
}

/// 当通过 /rule_editor 命名路由直接传入 DeepApp 规则时的兜底引导页
class DeepAppStudioRedirectPage extends StatelessWidget {
  final HikerRule rule;

  const DeepAppStudioRedirectPage({super.key, required this.rule});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('墨海原生：${rule.title}')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '请在 DeepCloud 工作台 (/dsl-studio) 或端侧 MCP 编辑墨海原生规则',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      '客户端不对 DeepPage DSL 结构使用旧版 JS 表单，避免破坏声明式组件与数据管道。外部 AI Agent 可通过 MCP 直接改稿、校验与热预览。',
                      style: TextStyle(fontSize: 13.5, height: 1.45),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        OutlinedButton(
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const AgentBridgeSubpage()),
                          ),
                          child: const Text('MCP 与局域网设置'),
                        ),
                        FilledButton.tonal(
                          onPressed: () => DeepAppStudioGuideDialog._copyText(
                            context,
                            DeepAppStudioGuideDialog._formatSourceJson(rule.sourceJson),
                            '已复制 DeepApp JSON',
                          ),
                          child: const Text('复制原生 JSON'),
                        ),
                        FilledButton(
                          onPressed: () => DeepAppStudioGuideDialog._openSandboxPreview(context, rule),
                          child: const Text('打开真机沙箱预览'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
