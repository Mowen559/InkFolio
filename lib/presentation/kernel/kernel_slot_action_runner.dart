import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../core/dsl/dsl_action_executor.dart';
import '../../core/dsl/dsl_capability_policy.dart';
import '../../core/dsl/dsl_host_bridge.dart';
import '../../core/dsl/dsl_isolate_executor.dart';
import '../../core/kernel/contribution_models.dart';
import '../dsl/deep_app_host_page.dart';
import '../dsl/dsl_capability_dialog.dart';
import 'kernel_slot_modal_host.dart';

/// 通用微内核插槽动作执行器：支持 `fetchPipeline`、`hostQuery`、`toast`、`navigate` / `openModal`。
Future<void> runKernelSlotActions(
  BuildContext context,
  ContributedSlotDescriptor slot,
) async {
  final actions = slot.actions.isNotEmpty
      ? slot.actions
      : (slot.action != null ? [slot.action!] : const <Map<String, dynamic>>[]);
  if (actions.isEmpty) return;

  final hasPipeline = actions.any((a) => '${a['type'] ?? ''}'.trim() == 'fetchPipeline');
  if (hasPipeline) {
    final pkg = await DslAppRepository.resolveAppById(slot.providerId);
    if (pkg != null && context.mounted) {
      final exec = DslIsolateExecutor(
        appResolver: DslAppRepository.resolveAppById,
        capabilityPolicy: DslCapabilityPolicy(
          prompt: (app, cap, res) => showDslCapabilityDialog(context, app, cap, res),
        ),
      );
      await DslActionExecutor(pipelineExecutor: exec).executeActions(
        actions: actions,
        pkg: pkg,
        state: const {},
        appState: pkg.appState,
        route: const {},
        form: const {},
        uiContext: context,
        onStateUpdated: (_) {},
        onNavigate: (page, params) {
          if (!context.mounted) return;
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => DeepAppHostPage(pkg: pkg, initialPage: page, routeParams: params),
            ),
          );
        },
      );
      return;
    }
  }

  for (final act in actions) {
    final type = '${act['type'] ?? ''}'.trim();
    if (type == 'hostQuery') {
      final res = await DslHostBridge.executeHostQuery(
        act,
        const {},
        appId: slot.providerId,
        dio: Dio(),
      );
      if (!context.mounted) continue;
      if (res is Map && res['ok'] == false && '${res['error'] ?? ''}'.trim().isNotEmpty) {
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('${res['error']}')));
        break;
      }
      final okMsg = act['successToast']?.toString().trim() ?? '';
      if (okMsg.isNotEmpty) {
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(okMsg)));
      }
    } else if (type == 'toast') {
      final msg = act['message']?.toString().trim() ?? '';
      if (msg.isNotEmpty && context.mounted) {
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(msg)));
      }
    } else if (type == 'openModal') {
      final pkg = await DslAppRepository.resolveAppById(slot.providerId);
      if (pkg == null || !context.mounted) continue;
      final page = act['page']?.toString().trim() ?? slot.entryPage ?? pkg.entryPage;
      final title = act['title']?.toString().trim().isNotEmpty == true
          ? act['title'].toString().trim()
          : (slot.label.isNotEmpty ? slot.label : pkg.name);
      await showKernelSlotModal(
        context,
        slot: slot,
        title: title,
        entryPage: page,
      );
    } else if (type == 'navigate') {
      final pkg = await DslAppRepository.resolveAppById(slot.providerId);
      if (pkg == null || !context.mounted) continue;
      final page = act['page']?.toString().trim() ?? slot.entryPage ?? pkg.entryPage;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => DeepAppHostPage(pkg: pkg, initialPage: page),
        ),
      );
    }
  }
}
