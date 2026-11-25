import 'dart:async';
import 'agent_models.dart';

/// 待执行外部指令排队队列（保障冷启动时数据库、设置和首帧路由就绪后再消费）
class PendingActionQueue {
  static final PendingActionQueue instance = PendingActionQueue._internal();
  PendingActionQueue._internal();

  /// 允许单元测试构建隔离实例
  PendingActionQueue.forTesting();

  final List<AgentInvocation> _queue = [];
  Future<AgentResult> Function(AgentInvocation invocation)? _executor;
  bool _isReady = false;
  bool _isDraining = false;

  bool get isReady => _isReady;
  int get pendingLength => _queue.length;

  /// 绑定真实执行器并标记系统就绪，立即冲刷积压指令
  Future<void> markReady(Future<AgentResult> Function(AgentInvocation invocation) executor) async {
    _executor = executor;
    _isReady = true;
    await _drain();
  }

  /// 入队或立即执行（冷启动未就绪时入队等待）
  Future<AgentResult> enqueueOrRun(AgentInvocation invocation) async {
    if (_isReady && _executor != null && !_isDraining && _queue.isEmpty) {
      return await _executor!(invocation);
    }
    _queue.add(invocation);
    if (_isReady && _executor != null) {
      await _drain();
    }
    return AgentResult.queued();
  }

  Future<void> _drain() async {
    if (_isDraining || !_isReady || _executor == null) return;
    _isDraining = true;
    try {
      while (_queue.isNotEmpty) {
        final next = _queue.removeAt(0);
        try {
          await _executor!(next);
        } catch (_) {
          // 单个冷启动任务异常不得阻塞后续排队指令
        }
      }
    } finally {
      _isDraining = false;
    }
  }

  void resetForTesting() {
    _queue.clear();
    _executor = null;
    _isReady = false;
    _isDraining = false;
  }
}
