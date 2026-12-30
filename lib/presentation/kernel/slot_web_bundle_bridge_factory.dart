import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/agent/agent_models.dart';
import '../../core/agent/app_command_bus.dart';
import '../../core/database/app_database.dart';
import '../../core/dsl/dsl_isolate_executor.dart';
import '../../core/dsl/dsl_role_dispatcher.dart';
import '../../core/kernel/bridge_namespace_registry.dart';
import '../../core/kernel/host_slot_context_hub.dart';
import '../../core/kernel/player_slot_bridge.dart';
import '../../core/kernel/web_bundle_bridge_dispatcher.dart';

/// 从 `slot_carrier_host.dart` 抽出的 WebBundle 桥接分发器构建工厂（保持宿主文件 ≤ 500 行）
class SlotWebBundleBridgeFactory {
  SlotWebBundleBridgeFactory._();

  static WebBundleBridgeDispatcher build({
    required String providerId,
    required List<String> Function() permissionsProvider,
    required Map<String, dynamic> Function() readOnlyContextProvider,
    required Map<String, dynamic> Function() themeTokensProvider,
    required bool Function() isMounted,
    required BuildContext Function() contextProvider,
    required String? Function() slotEventChannelProvider,
    void Function(String eventName, Map<String, dynamic> payload)? onSlotEvent,
  }) {
    BridgeNamespaceRegistry.instance.ensureBuiltinsRegistered();
    return WebBundleBridgeDispatcher(
      providerId: providerId,
      permissions: permissionsProvider(),
      permissionsProvider: permissionsProvider,
      readOnlyContextProvider: readOnlyContextProvider,
      playerSnapshotProvider: () => PlayerSlotBridge.instance.snapshotNotifier.value.toJson(),
      themeTokensProvider: themeTokensProvider,
      storageGet: AppDatabase.instance.getVar,
      storageSet: AppDatabase.instance.putVar,
      storageRemove: AppDatabase.instance.clearVar,
      playerCommand: (command, payload) => PlayerSlotBridge.instance.dispatchCommand(
        command: command,
        grantedPermissions: permissionsProvider(),
        payload: payload,
      ),
      frameCapturer: ({format = 'image/jpeg', timeoutMs = 3000, maxWidth, quality = 80}) =>
          PlayerSlotBridge.instance.captureFrame(
        grantedPermissions: permissionsProvider(),
        format: format,
        timeoutMs: timeoutMs,
        maxWidth: maxWidth,
        quality: quality,
      ),
      capabilitiesProvider: () =>
          PlayerSlotBridge.instance.getCapabilities(grantedPermissions: permissionsProvider()),
      configApplier: (patch) =>
          PlayerSlotBridge.instance.configure(grantedPermissions: permissionsProvider(), patch: patch),
      roleInvoker: ({
        required role,
        required pipeline,
        required params,
        required mode,
        required protocol,
      }) =>
          DslRoleDispatcher.executeCallRole(
        {
          'op': 'callRole',
          'role': role,
          'pipeline': pipeline,
          'params': params,
          'mode': mode,
          if (protocol.isNotEmpty) 'protocol': protocol,
        },
        DslIsolateExecutor(),
        hostAppId: providerId,
        appResolver: DslAppRepository.resolveAppById,
        cancelToken: CancelToken(),
        bypassCache: true,
      ),
      navigatorInvoker: (tool, args) async {
        final res = await AppCommandBus.instance.dispatch(
          AgentInvocation(tool: tool, args: args, channelMode: AgentChannelMode.direct),
        );
        return (
          ok: res.isOk,
          message: res.message ?? (res.isOk ? 'ok' : (res.errorCode ?? 'error')),
          data: res.data,
        );
      },
      openUrl: (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
      showToast: (msg) {
        if (isMounted()) {
          ScaffoldMessenger.of(contextProvider()).showSnackBar(SnackBar(content: Text(msg)));
        }
      },
      slotEventEmitter: (name, payload) {
        if (onSlotEvent != null) {
          onSlotEvent(name, payload);
          return true;
        }
        return HostSlotContextHub.instance.emitToChannel(slotEventChannelProvider(), name, payload);
      },
    );
  }
}
