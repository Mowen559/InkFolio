/// 进程内外部音源短熔断器：连续失败 2 次自动冷却 60 秒，任一成功立即清零
class SourceCircuitBreaker {
  SourceCircuitBreaker._();

  static final SourceCircuitBreaker instance = SourceCircuitBreaker._();

  static const int failureThreshold = 2;
  static const Duration defaultCooldown = Duration(seconds: 60);

  final Map<String, _BreakerState> _states = {};

  bool isOpen(String sourceId, {DateTime? now}) {
    final st = _states[sourceId];
    if (st == null) return false;
    final current = (now ?? DateTime.now()).millisecondsSinceEpoch;
    if (st.cooldownUntilMs > current) return true;
    if (st.cooldownUntilMs > 0) {
      // 冷却结束进入半开态，允许下一次探测请求通过
      st.cooldownUntilMs = 0;
    }
    return false;
  }

  int failureCountOf(String sourceId) => _states[sourceId]?.consecutiveFailures ?? 0;

  void recordSuccess(String sourceId) {
    _states.remove(sourceId);
  }

  void recordFailure(
    String sourceId, {
    Duration cooldown = defaultCooldown,
    DateTime? now,
  }) {
    final st = _states.putIfAbsent(sourceId, () => _BreakerState());
    st.consecutiveFailures++;
    if (st.consecutiveFailures >= failureThreshold) {
      st.cooldownUntilMs = (now ?? DateTime.now()).millisecondsSinceEpoch + cooldown.inMilliseconds;
    }
  }

  void resetAll() {
    _states.clear();
  }
}

class _BreakerState {
  int consecutiveFailures = 0;
  int cooldownUntilMs = 0;
}
