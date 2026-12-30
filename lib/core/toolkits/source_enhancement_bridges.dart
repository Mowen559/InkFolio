import '../kernel/bridge_namespace_registry.dart';
import '../network/managed_proxy_runtime_service.dart';
import 'danmaku_source_bridge.dart';
import 'hls_ad_rule_source_bridge.dart';

/// 源管理能力增强插件启动装配入口（保持 `main.dart` 精简）
class SourceEnhancementBridges {
  SourceEnhancementBridges._();

  static void attachAll() {
    HlsAdRuleSourceBridge.attach();
    DanmakuSourceBridge.attach();
    BridgeNamespaceRegistry.instance.ensureBuiltinsRegistered();
    ManagedProxyRuntimeService.instance.attachLifecycleHooks();
  }
}
