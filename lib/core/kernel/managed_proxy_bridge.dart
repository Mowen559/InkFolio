import 'package:file_picker/file_picker.dart';
import '../network/managed_proxy_runtime_service.dart';
import '../network/proxy_engine_adapter.dart';

/// 受控代理内核 WebBundle 桥接器（严格校验 `proxy.manage` 敏感权限 + 透传插件 `providerId` 所有权与命名空间隔离）
class ManagedProxyBridge {
  ManagedProxyBridge._();
  static final ManagedProxyBridge instance = ManagedProxyBridge._();

  Future<Map<String, dynamic>> dispatchBridgeAction(
    String action,
    Map<String, dynamic> payload, {
    required List<String> grantedPermissions,
    String? providerId,
    ManagedProxyRuntimeService? serviceOverride,
  }) async {
    if (!grantedPermissions.contains('proxy.manage')) {
      return {'ok': false, 'message': '未授权 proxy.manage 权限'};
    }
    final svc = serviceOverride ?? ManagedProxyRuntimeService.instance;
    final takeOver = payload['takeOver'] == true;
    final engineId = payload['engineId']?.toString();

    switch (action.trim()) {
      case 'getStatus':
        return {'ok': true, 'data': await svc.getStatus()};
      case 'listEngines':
        return {'ok': true, 'data': ProxyEngineRegistry.instance.listDescriptors()};
      case 'getLogs':
        final limit = int.tryParse('${payload['limit'] ?? 80}') ?? 80;
        return {'ok': true, 'data': svc.getLogs(limit: limit)};
      case 'setAutoStart':
        return svc.setAutoStart(payload['enabled'] == true);
      case 'pickAndImportBinary':
        final picked = await FilePicker.pickFiles(
          dialogTitle: '选择代理内核可执行文件或压缩包 (.exe / .zip / .gz)',
          type: FileType.any,
        );
        final path = picked?.files.single.path;
        if (path == null || path.trim().isEmpty) return {'ok': false, 'message': '已取消选择内核文件'};
        return svc.importLocalBinary(
          path,
          expectedSha256: payload['expectedSha256']?.toString(),
          engineId: engineId,
          ownerProviderId: providerId,
          takeOver: takeOver,
        );
      case 'downloadRuntime':
        final rawManifest = payload['manifest'];
        return svc.downloadRuntime(
          downloadUrl: payload['downloadUrl']?.toString(),
          expectedSha256: payload['expectedSha256']?.toString(),
          manifest: rawManifest is Map ? Map<String, dynamic>.from(rawManifest) : null,
          engineId: engineId,
          ownerProviderId: providerId,
          takeOver: takeOver,
        );
      case 'listProfiles':
        return {'ok': true, 'data': await svc.profileStore.listProfiles(providerId: providerId)};
      case 'saveProfile':
        return svc.profileStore.saveProfile(
          providerId: providerId,
          id: payload['id']?.toString(),
          name: '${payload['name'] ?? ''}',
          url: '${payload['url'] ?? ''}',
          raw: '${payload['raw'] ?? ''}',
          format: '${payload['format'] ?? 'clash_yaml'}',
          nodeCount: int.tryParse('${payload['nodeCount'] ?? 0}') ?? 0,
          byType: payload['byType'] is Map ? Map<String, dynamic>.from(payload['byType'] as Map) : const {},
          primaryGroup: '${payload['primaryGroup'] ?? ''}',
        );
      case 'loadProfile':
        return svc.profileStore.loadProfile('${payload['id'] ?? ''}', providerId: providerId);
      case 'deleteProfile':
        return svc.profileStore.deleteProfile('${payload['id'] ?? ''}', providerId: providerId);
      case 'uninstallRuntime':
        return svc.uninstallRuntime(ownerProviderId: providerId, takeOver: takeOver);
      case 'start':
        return svc.start(
          rawYaml: '${payload['yaml'] ?? ''}',
          engineId: engineId,
          ownerProviderId: providerId,
          takeOver: takeOver,
          clashMode: '${payload['clashMode'] ?? 'rule'}',
          appRoutingMode: '${payload['appRoutingMode'] ?? 'smart'}',
          enableSystemProxy: payload['enableSystemProxy'] == true,
        );
      case 'stop':
        return svc.stop(ownerProviderId: providerId, takeOver: takeOver);
      case 'applyConfig':
        return svc.applyConfig(
          rawYaml: '${payload['yaml'] ?? ''}',
          clashMode: payload['clashMode']?.toString(),
          ownerProviderId: providerId,
          takeOver: takeOver,
        );
      case 'setRoutingMode':
        return svc.setRoutingMode(
          appRoutingMode: payload['appRoutingMode']?.toString(),
          clashMode: payload['clashMode']?.toString(),
          ownerProviderId: providerId,
          takeOver: takeOver,
        );
      case 'setSystemProxy':
        return svc.setSystemProxyEnabled(
          payload['enabled'] == true,
          ownerProviderId: providerId,
          takeOver: takeOver,
        );
      case 'controllerRequest':
        return svc.controllerRequest(
          method: '${payload['method'] ?? 'GET'}',
          path: '${payload['path'] ?? ''}',
          body: payload['body'],
        );
      default:
        return {'ok': false, 'message': '未知代理桥接动作: $action'};
    }
  }
}
