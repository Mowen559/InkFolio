import 'dart:async';
import '../dsl/dsl_isolate_executor.dart';
import 'contribution_models.dart';
import 'contribution_registry.dart';

typedef DeepAppToolExecutor = Future<dynamic> Function(
  String appId,
  String pipeline,
  Map<String, dynamic> args,
);

class ResolvedMcpToolEntry {
  final String exposedName;
  final ContributedMcpToolDescriptor descriptor;

  const ResolvedMcpToolEntry({required this.exposedName, required this.descriptor});

  Map<String, dynamic> toMcpJson() => {
        'name': exposedName,
        'description': descriptor.description,
        'inputSchema': descriptor.inputSchema,
      };
}

/// 端侧 MCP 能力反哺桥梁：
/// 1. 完全信任自动注册：遍历已启用小程序与 HikerAdapter 投影的 mcpTools；
/// 2. 冲突消解：与内置工具重名或多插件重名时自动映射为 `<appId>__<toolName>`；
/// 3. 超时熔断：统一限制单次工具调用超时，绝不拖垮宿主 MCP 网关。
class McpContributionBridge {
  static final McpContributionBridge instance = McpContributionBridge._();
  McpContributionBridge._();

  DeepAppToolExecutor? deepAppExecutorOverride;
  Duration executionTimeout = const Duration(seconds: 15);

  static String _sanitizePrefix(String raw) =>
      raw.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '_');

  List<ResolvedMcpToolEntry> resolveTools({
    Set<String> reservedNames = const {},
    ContributionRegistry? registry,
  }) {
    final reg = registry ?? ContributionRegistry.instance;
    final rawTools = reg.extensions.listMcpTools(onlyEnabled: true);
    final nameCount = <String, int>{};
    for (final t in rawTools) {
      nameCount[t.name] = (nameCount[t.name] ?? 0) + 1;
    }

    final resolved = <ResolvedMcpToolEntry>[];
    final usedNames = <String>{...reservedNames};
    for (final t in rawTools) {
      final hasConflict = reservedNames.contains(t.name) || (nameCount[t.name] ?? 0) > 1;
      var candidate = hasConflict ? '${_sanitizePrefix(t.providerId)}__${t.name}' : t.name;
      while (usedNames.contains(candidate)) {
        candidate = '${candidate}_alt';
      }
      usedNames.add(candidate);
      resolved.add(ResolvedMcpToolEntry(exposedName: candidate, descriptor: t));
    }
    return resolved;
  }

  ResolvedMcpToolEntry? findByExposedName(
    String name, {
    Set<String> reservedNames = const {},
    ContributionRegistry? registry,
  }) {
    for (final entry in resolveTools(reservedNames: reservedNames, registry: registry)) {
      if (entry.exposedName == name) return entry;
    }
    return null;
  }

  Future<Map<String, dynamic>> invokeTool(
    String name,
    Map<String, dynamic> args, {
    Set<String> reservedNames = const {},
    ContributionRegistry? registry,
  }) async {
    final entry = findByExposedName(name, reservedNames: reservedNames, registry: registry);
    if (entry == null) {
      return {'ok': false, 'errorCode': 'UNKNOWN_TOOL', 'message': '未找到动态贡献工具: $name'};
    }
    final desc = entry.descriptor;
    try {
      final result = await Future<dynamic>.sync(() async {
        if (desc.customInvoker != null) {
          return await desc.customInvoker!(args);
        }
        if (deepAppExecutorOverride != null) {
          return await deepAppExecutorOverride!(desc.providerId, desc.pipeline, args);
        }
        // hiker 系工具的 providerId 形如 'hiker:rule_xxx'，只存在于 HikerAdapter 投影，
        // 永远查不到 DeepApp 缓存；缺少 mcpExecutor 时必须给出精确诊断，而不是误报「小程序缺失」。
        if (desc.providerId.startsWith('hiker:')) {
          throw StateError(
            'hiker 贡献工具未接线执行器: ${desc.name} (providerId=${desc.providerId})；'
            '应由 DslHikerProviderInvoker.syncHikerRules 传入 mcpExecutor',
          );
        }
        final pkg = await DslAppRepository.resolveAppById(desc.providerId);
        if (pkg == null) {
          throw StateError('未找到贡献工具所属小程序: ${desc.providerId}');
        }
        final outcome = await DslIsolateExecutor(appResolver: DslAppRepository.resolveAppById).execute(
          pkg,
          desc.pipeline,
          {'params': args, 'state': const {}, 'route': const {}},
        );
        return outcome.data;
      }).timeout(executionTimeout);

      return {'ok': true, 'tool': entry.exposedName, 'providerId': desc.providerId, 'data': result};
    } on TimeoutException {
      return {
        'ok': false,
        'errorCode': 'TOOL_EXECUTION_TIMEOUT',
        'message': '工具 $name 执行超过 ${executionTimeout.inSeconds}s 已熔断',
      };
    } catch (e) {
      return {'ok': false, 'errorCode': 'EXECUTION_FAILED', 'message': '$e'};
    }
  }
}
