import '../logging/error_log_service.dart';
import 'agent_context_registry.dart';
import '../rules/authoring/rule_content.dart';
import 'agent_models.dart';
import 'agent_query_handlers.dart';
import 'agent_rule_preview_handlers.dart';
import 'agent_rule_query_handlers.dart';
import 'pending_action_queue.dart';

typedef AgentActionExecutor = Future<AgentResult> Function(AgentInvocation invocation);

/// 统一语义动作总线 (AppCommandBus)
/// 收口 MCP、DeepLink、AppFunctions、App Intents 与端内指令
class AppCommandBus {
  static final AppCommandBus instance = AppCommandBus(
    registry: AgentContextRegistry.instance,
    queue: PendingActionQueue.instance,
    dataSource: AgentDataSource.fromAppDatabase(),
  );

  final AgentContextRegistry registry;
  final PendingActionQueue queue;
  final AgentDataSource dataSource;
  final ErrorLogService? errorLogService;
  late final AgentQueryHandlers _queryHandlers = AgentQueryHandlers(
    registry: registry,
    dataSource: dataSource,
    errorLogService: errorLogService,
  );
  late final AgentRuleQueryHandlers _ruleQueryHandlers = AgentRuleQueryHandlers(
    dataSource: dataSource,
  );
  late final AgentRulePreviewHandlers _rulePreviewHandlers = AgentRulePreviewHandlers(
    dataSource: dataSource,
    onManualVerificationFallback: (url, reason) async {
      final handler = manualVerificationHandler;
      if (handler != null) {
        await handler(url, reason);
      }
    },
  );

  Future<void> Function(String url, String reason)? manualVerificationHandler;
  final Map<String, AgentActionExecutor> _actionHandlers = {};

  AppCommandBus({
    required this.registry,
    required this.queue,
    required this.dataSource,
    this.errorLogService,
  });

  /// 注册 UI 操控动作处理器（由页面或应用路由层挂载）
  void registerActionHandler(String toolName, AgentActionExecutor handler) {
    _actionHandlers[toolName] = handler;
  }

  void registerActionHandlers(Map<String, AgentActionExecutor> handlers) {
    _actionHandlers.addAll(handlers);
  }

  /// 标记界面首帧与数据库就绪并消费冷启动排队指令
  Future<void> markSystemReady() => queue.markReady(executeDirect);

  /// 统一调用入口：只读查询立即执行；UI 动作未就绪时自动排队
  Future<AgentResult> dispatch(AgentInvocation invocation) async {
    final descriptor = AgentToolCatalog.findByName(invocation.tool);
    if (descriptor == null) {
      return AgentResult.error(
        AgentErrorCode.unknownTool,
        '未注册的工具指令: ${invocation.tool}',
      );
    }

    if (descriptor.category == AgentToolCategory.query) {
      return _dispatchQuery(invocation);
    }
    return queue.enqueueOrRun(invocation);
  }

  /// 执行层直调入口（供队列冲刷或已就绪状态下调用）
  Future<AgentResult> executeDirect(AgentInvocation invocation) async {
    final descriptor = AgentToolCatalog.findByName(invocation.tool);
    if (descriptor == null) {
      return AgentResult.error(
        AgentErrorCode.unknownTool,
        '未注册的工具指令: ${invocation.tool}',
      );
    }

    if (descriptor.category == AgentToolCategory.query) {
      return _dispatchQuery(invocation);
    }

    final handler = _actionHandlers[invocation.tool];
    if (handler == null) {
      return AgentResult.error(
        AgentErrorCode.executionFailed,
        '动作处理器尚未挂载: ${invocation.tool}',
      );
    }
    try {
      return await handler(invocation);
    } catch (e) {
      return AgentResult.error(
        AgentErrorCode.executionFailed,
        '执行 ${invocation.tool} 失败: $e',
      );
    }
  }

  Future<AgentResult> _dispatchQuery(AgentInvocation invocation) async {
    try {
      return await _dispatchQueryRaw(invocation);
    } on AuthoringFailure catch (e) {
      return AgentResult.error(e.code, e.message, data: e.data);
    }
  }

  Future<AgentResult> _dispatchQueryRaw(AgentInvocation invocation) async {
    switch (invocation.tool) {
      case 'get_app_context':
        return _queryHandlers.getAppContext();
      case 'get_error_logs':
        return _queryHandlers.getErrorLogs(invocation.args);
      case 'list_rules':
        return _queryHandlers.listRules(invocation.args);
      case 'search_media':
        return _queryHandlers.searchMedia(
          invocation.args,
          channelMode: invocation.channelMode,
        );
      case 'list_history':
        return _queryHandlers.listHistory(invocation.args);
      case 'list_favorites':
        return _queryHandlers.listFavorites(invocation.args);
      case 'get_rule':
        return _ruleQueryHandlers.getRule(invocation.args);
      case 'validate_rule':
        return _ruleQueryHandlers.validateRule(invocation.args);
      case 'patch_rule_draft':
        return _ruleQueryHandlers.patchRuleDraft(invocation.args);
      case 'test_rule_draft':
        return _ruleQueryHandlers.testRuleDraft(invocation.args);
      case 'get_rule_debug_logs':
        return _ruleQueryHandlers.getRuleDebugLogs(invocation.args);
      case 'get_rule_dev_guide':
        return _ruleQueryHandlers.getRuleDevGuide(invocation.args);
      case 'generate_deep_app':
        return _ruleQueryHandlers.generateDeepApp(invocation.args);
      case 'list_host_capabilities':
        return _ruleQueryHandlers.listHostCapabilities(invocation.args);
      case 'save_rule':
        return _ruleQueryHandlers.saveRule(invocation.args);
      case 'inspect_target_page':
        return _rulePreviewHandlers.inspectTargetPage(invocation.args);
      default:
        return AgentResult.error(
          AgentErrorCode.unknownTool,
          '未知查询工具: ${invocation.tool}',
        );
    }
  }
}
