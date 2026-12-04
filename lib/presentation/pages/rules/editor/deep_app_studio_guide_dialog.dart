import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/dsl/dsl_lan_preview_handler.dart';
import '../../../../domain/dsl/deep_page_models.dart';
import '../../../../domain/models/rule.dart';
import '../../../dsl/dsl_preview_page.dart';

/// 墨海原生规则（DeepPage DSL v1）引导前往桌面端 DeepCloud 工作台提示卡片与弹窗
///
/// 防止将声明式 `DeepApp` 规则误导入旧版海阔 JS 表单造成结构破坏，
/// 同时保留复制原生 JSON、分享及本地沙箱热预览能力。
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
      builder: (ctx) => DeepAppStudioGuideDialog(
        rule: rule,
        onOpenShareSheet: onOpenShareSheet,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      icon: Icon(Icons.auto_awesome_mosaic_outlined, color: theme.colorScheme.primary, size: 32),
      title: Text('墨海原生规则：${rule.title}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '该规则基于 DeepPage DSL v1（声明式管道 + 跨端原子/复合组件），请在桌面端 DeepCloud（/dsl-studio 可视化工作台）中编排修改，再通过局域网热推送或 dcapp1: / dccloud:// 导入客户端。',
              style: TextStyle(fontSize: 13.5, height: 1.45),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer.withAlpha(70),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text(
                'AI 与 MCP 能力提示：端侧 MCP 已开放全量规则与能力字典工具（list_host_capabilities / get_rule_dev_guide(topic="host_capabilities"|"ui_kit") / get_rule / validate_rule / test_rule_draft / save_rule / preview_deep_app）及文档资源 deepcloud://docs/ui-components-kit、deepcloud://docs/host-capabilities，可直接辅助生成与热预览。',
                style: TextStyle(fontSize: 12, height: 1.4),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            final pretty = _formatSourceJson(rule.sourceJson);
            Clipboard.setData(ClipboardData(text: pretty));
            Navigator.of(context).pop();
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('已复制 DeepApp 完整 JSON')),
            );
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
          child: const Text('知道了'),
        ),
      ],
    );
  }

  static void _openSandboxPreview(BuildContext context, HikerRule rule) {
    _openSandboxPreviewWith(Navigator.of(context), ScaffoldMessenger.maybeOf(context), rule);
  }

  static void _openSandboxPreviewWith(
    NavigatorState nav,
    ScaffoldMessengerState? messenger,
    HikerRule rule,
  ) {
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
        nav.push(
          MaterialPageRoute(builder: (_) => const DslSandboxPreviewPage()),
        );
        return;
      }
    } catch (_) {}
    messenger?.showSnackBar(
      const SnackBar(content: Text('未能解析有效的 DeepApp JSON 载荷')),
    );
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
                      '请在 DeepCloud 桌面端工作台 (/dsl-studio) 编辑墨海原生规则',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      '客户端不对 DeepPage DSL v1 结构使用旧版海阔 JS 表单，避免破坏声明式组件与数据管道。外部 AI Agent 可继续通过 MCP 直接校验、试跑和热预览本规则。',
                      style: TextStyle(fontSize: 13.5, height: 1.45),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton.tonal(
                          onPressed: () {
                            Clipboard.setData(
                              ClipboardData(text: DeepAppStudioGuideDialog._formatSourceJson(rule.sourceJson)),
                            );
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('已复制 DeepApp JSON')),
                            );
                          },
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
