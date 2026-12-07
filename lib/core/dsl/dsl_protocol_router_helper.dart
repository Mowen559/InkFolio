import '../../domain/dsl/deep_page_models.dart';
import '../kernel/contribution_registry.dart';
import 'dsl_isolate_executor.dart';
import 'dsl_role_dispatcher.dart';

/// 跨应用按角色 + 协议解析目标小程序 ID（支持 `navigate(role, protocol, page)`）
class DslProtocolRouterHelper {
  DslProtocolRouterHelper._();

  static Future<String?> resolveTargetAppId({
    required Map<String, dynamic> act,
    required DslIsolateExecutor pipelineExecutor,
  }) async {
    final explicitApp = '${act['app'] ?? ''}'.trim();
    if (explicitApp.isNotEmpty) return explicitApp;

    final role = '${act['role'] ?? ''}'.trim();
    if (role.isEmpty) return null;
    final protocol = '${act['protocol'] ?? ''}'.trim().toLowerCase();
    final targetPage = '${act['page'] ?? ''}'.trim();

    bool matches(DeepAppPackage pkg) {
      if (!DslRoleDispatcher.matchesProtocol(pkg, protocol)) return false;
      if (targetPage.isNotEmpty && !pkg.pages.containsKey(targetPage)) return false;
      return true;
    }

    if (pipelineExecutor.roleResolver != null) {
      final list = await pipelineExecutor.roleResolver!(role, 'first-success');
      for (final pkg in list) {
        if (matches(pkg)) return pkg.id;
      }
      return null;
    }

    final descriptors = ContributionRegistry.instance.providers.listByRole(role, onlyEnabled: true);
    final resolver = pipelineExecutor.appResolver ?? DslAppRepository.resolveAppById;
    final seen = <String>{};
    for (final desc in descriptors) {
      if (!seen.add(desc.providerId)) continue;
      final pkg = await resolver(desc.providerId);
      if (pkg != null && matches(pkg)) return pkg.id;
    }
    return null;
  }

  static Future<void> handleNavigate({
    required Map<String, dynamic> rawAct,
    required Map<String, dynamic> act,
    required DeepAppPackage pkg,
    required DslIsolateExecutor pipelineExecutor,
    required void Function(String pageKey, Map<String, dynamic> params) onNavigate,
    void Function(String pageKey, Map<String, dynamic> params, String mode, List<Map<String, dynamic>>? onReturn)? onNavigateEx,
    required Future<bool> Function(String appId, String pageKey, Map<String, dynamic> params)? onNavigateApp,
    required Future<void> Function(List<Map<String, dynamic>> acts) runFallback,
  }) async {
    final hasExternal = '${act['app'] ?? ''}'.trim().isNotEmpty || '${act['role'] ?? ''}'.trim().isNotEmpty;
    final targetApp = hasExternal
        ? (await resolveTargetAppId(act: act, pipelineExecutor: pipelineExecutor) ?? '')
        : '';
    final nextPage = act['page']?.toString() ?? pkg.entryPage;
    final params = act['params'] is Map ? Map<String, dynamic>.from(act['params']) : <String, dynamic>{};
    final mode = '${act['mode'] ?? 'push'}'.trim() == 'replace' ? 'replace' : 'push';
    final onReturn = rawAct['onReturn'] is List
        ? (rawAct['onReturn'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : null;
    if (hasExternal && targetApp != pkg.id) {
      final opened = (targetApp.isNotEmpty && onNavigateApp != null)
          ? await onNavigateApp(targetApp, nextPage, params)
          : false;
      if (!opened && rawAct['fallback'] is List) {
        final fb = (rawAct['fallback'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        await runFallback(fb);
      }
      return;
    }
    if (onNavigateEx != null) {
      onNavigateEx(nextPage, params, mode, onReturn);
    } else {
      onNavigate(nextPage, params);
    }
  }
}
