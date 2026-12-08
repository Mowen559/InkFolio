import 'dart:async';

/// 在执行生命周期内传播运行身份；不持有页面或可销毁上下文。
class AuthoringRunContext {
  static final _key = Object();
  final String runId;
  final String caseId;
  final void Function(Map<String, dynamic>) onLog;
  bool active = true;
  AuthoringRunContext(this.runId, this.caseId, this.onLog);
  static AuthoringRunContext? get current => Zone.current[_key] as AuthoringRunContext?;
  Future<T> run<T>(Future<T> Function() action) => runZoned(action, zoneValues: {_key: this});
}
