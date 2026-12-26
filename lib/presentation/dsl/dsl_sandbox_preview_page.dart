import 'package:flutter/material.dart';
import '../../core/agent/agent_context_registry.dart';
import '../../core/dsl/dsl_isolate_executor.dart';
import '../../core/dsl/dsl_lan_preview_handler.dart';
import 'deep_page_renderer.dart';
import '../../core/rules/authoring/authoring_preview.dart';

/// 隔离沙箱热预览页：接收 Electron 工作台热推时原地自动热更新，未点击保存前不污染正式应用库
class DslSandboxPreviewPage extends StatefulWidget {
  const DslSandboxPreviewPage({super.key});

  @override
  State<DslSandboxPreviewPage> createState() => _DslSandboxPreviewPageState();
}

class _DslSandboxPreviewPageState extends State<DslSandboxPreviewPage> {
  @override
  void initState() {
    super.initState();
    DslLanPreviewHandler.previewConsumers++;
    AgentContextRegistry.instance.register(AgentPageHandle(
      token: 'dsl_preview_active',
      route: '/dsl_preview',
      ruleTitle: DslLanPreviewHandler.latestSession.value?.package.name,
      onBack: () async => mounted ? await Navigator.of(context).maybePop() : false,
    ));
  }

  @override
  void dispose() {
    AgentContextRegistry.instance.unregister('dsl_preview_active');
    DslLanPreviewHandler.previewConsumers--;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DslLanPreviewSession?>(
      valueListenable: DslLanPreviewHandler.latestSession,
      builder: (context, session, _) {
        if (session == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('工作台真机热预览')),
            body: const Center(child: Text('等待桌面工作台推送预览载荷...')),
          );
        }

        return Stack(
          children: [
            DeepAppHostPage(
              key: ValueKey('${session.package.id}_${session.packageHash}_${session.receivedAtMs}'),
              pkg: session.package,
              onPreviewStatus: session.authoringRunId == null
                  ? null
                  : (phase, error) {
                      AuthoringPreview.instance.ack(session.authoringRunId,
                          revision: session.authoringRevision!,
                          contentHash: session.authoringContentHash!,
                          phase: phase,
                          error: error);
                    },
            ),
            Positioned(
              right: 16,
              bottom: 20,
              child: FloatingActionButton.extended(
                onPressed: () async {
                  await DslAppRepository.saveRawPackageJson(session.rawPackageJson);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('已保存安装微应用：${session.package.name}')),
                    );
                  }
                },
                icon: const Icon(Icons.download_done_rounded),
                label: Text('保存安装 (${session.packageHash.isEmpty ? "预览" : session.packageHash.substring(0, 6)})'),
              ),
            ),
          ],
        );
      },
    );
  }
}
