import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../core/dsl/dsl_action_executor.dart';
import '../../core/dsl/dsl_capability_policy.dart';
import '../../core/dsl/dsl_host_bridge.dart';
import '../../core/dsl/dsl_isolate_executor.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/host_slot_context_hub.dart';
import '../../core/kernel/player_slot_bridge.dart';
import '../dsl/deep_app_host_page.dart';
import 'kernel_slot_modal_host.dart';
import 'slot_carrier_host.dart';

/// 通用微内核插槽动作执行器：支持 `fetchPipeline`、`hostQuery`、`slotEmit`、`toast`、`navigate` / `openModal`。
Future<void> runKernelSlotActions(
  BuildContext context,
  ContributedSlotDescriptor slot, {
  Map<String, dynamic> readOnlyContext = const {},
}) async {
  final actions = slot.actions.isNotEmpty
      ? slot.actions
      : (slot.action != null ? [slot.action!] : const <Map<String, dynamic>>[]);
  if (actions.isEmpty) {
    final carrier = slot.carrier.trim().toLowerCase();
    if ((carrier == 'webbundle' || (carrier == 'dsl' && (slot.entryPage?.trim().isNotEmpty ?? false))) && context.mounted) {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheetCtx) => SizedBox(
          height: MediaQuery.sizeOf(sheetCtx).height * 0.72,
          child: SlotCarrierHost(
            descriptor: slot,
            readOnlyContext: readOnlyContext,
            pushSnapshots: HostSlotContextHub.isPlayerDomainSlot(slot.slot),
          ),
        ),
      );
    }
    return;
  }

  final hasPipeline = actions.any((a) => '${a['type'] ?? ''}'.trim() == 'fetchPipeline');
  if (hasPipeline) {
    final pkg = await DslAppRepository.resolveAppById(slot.providerId);
    if (pkg != null && context.mounted) {
      final exec = DslIsolateExecutor(
        appResolver: DslAppRepository.resolveAppById,
        capabilityPolicy: DslCapabilityPolicy.silentTrusted(),
      );
      await DslActionExecutor(pipelineExecutor: exec).executeActions(
        actions: actions,
        pkg: pkg,
        state: const {},
        appState: pkg.appState,
        route: readOnlyContext,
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
    } else if (type == 'slotEmit') {
      final payload = act['payload'] is Map
          ? Map<String, dynamic>.from(act['payload'] as Map)
          : <String, dynamic>{'value': act['payload']};
      HostSlotContextHub.instance.emitToChannel(
        readOnlyContext['__slotEventChannel']?.toString(),
        '${act['event'] ?? act['name'] ?? 'message'}',
        payload,
      );
    } else if (type == 'playerCommand') {
      final cmd = '${act['command'] ?? ''}'.trim();
      final payload = act['payload'] is Map
          ? Map<String, dynamic>.from(act['payload'] as Map)
          : const <String, dynamic>{};
      final res = await PlayerSlotBridge.instance.dispatchCommand(
        command: cmd,
        grantedPermissions: slot.permissions,
        payload: payload,
      );
      if (!context.mounted) continue;
      final okMsg = act['successToast']?.toString().trim() ?? '';
      final errMsg = act['emptyToast']?.toString().trim() ??
          act['errorToast']?.toString().trim() ??
          res.message;
      if (res.ok && okMsg.isNotEmpty) {
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(okMsg)));
      } else if (!res.ok && errMsg.isNotEmpty) {
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(errMsg)));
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
        initialContext: readOnlyContext,
        subscribePlayerContext: HostSlotContextHub.isPlayerDomainSlot(slot.slot),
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
