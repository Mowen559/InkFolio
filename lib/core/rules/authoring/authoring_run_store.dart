import 'dart:async';
import 'dart:math';
import 'authoring_output.dart';
import 'rule_content.dart';

class AuthoringRun {
  final String runId;
  final String requestId;
  final String signature;
  final String contentHash;
  final DateTime createdAt;
  final List<Map<String, dynamic>> logs = [];
  final Completer<Map<String, dynamic>> completion = Completer();
  Map<String, dynamic>? report;
  AuthoringRun(this.runId, this.requestId, this.signature, this.contentHash,
      this.createdAt);
  bool get active => !completion.isCompleted;
  void log(Map<String, dynamic> row) {
    logs.add(Map<String, dynamic>.from(
        AuthoringOutput.safe({...row, 'runId': runId}) as Map));
    if (logs.length > 200) logs.removeAt(0);
  }

  void finish(Map<String, dynamic> value) {
    if (!active) return;
    report = AuthoringOutput.bounded({
      ...value,
      'runId': runId,
      'requestId': requestId,
      'contentHash': contentHash
    });
    completion.complete(report!);
  }
}

/// 有界运行回执，不保存完整规则/网页；只在调用对象生命周期内存在。
class AuthoringRunStore {
  static final instance = AuthoringRunStore();
  final DateTime Function() now;
  final int capacity;
  final Duration ttl;
  final String session = Random.secure().nextInt(1 << 32).toRadixString(16);
  int _serial = 0;
  final _runs = <String, AuthoringRun>{};
  final _expired = <String>{};
  AuthoringRunStore(
      {DateTime Function()? clock,
      this.capacity = 32,
      this.ttl = const Duration(minutes: 15)})
      : now = clock ?? DateTime.now;
  void _expire() {
    final victims = _runs.values
        .where((r) => !r.active && now().difference(r.createdAt) > ttl)
        .toList();
    for (final r in victims) {
      _runs.remove(r.runId);
      _expired.add(r.runId);
      _expired.add(r.requestId);
    }
    while (_expired.length > 64) {
      _expired.remove(_expired.first);
    }
  }

  AuthoringRun? find(String id) {
    _expire();
    if (_runs.containsKey(id)) return _runs[id];
    for (final r in _runs.values) {
      if (r.requestId == id) return r;
    }
    return null;
  }

  ({AuthoringRun run, bool fresh}) begin(
      String? request, String signature, String hash) {
    _expire();
    final requestId = request?.trim();
    if (requestId != null && requestId.isNotEmpty) {
      final existing = find(requestId);
      if (existing != null) {
        if (existing.signature != signature) {
          throw const AuthoringFailure(
              'REQUEST_CONFLICT', '同 requestId 不能用于不同内容');
        }
        return (run: existing, fresh: false);
      }
      if (_expired.contains(requestId)) {
        throw const AuthoringFailure('RECEIPT_EXPIRED', '请求回执已过期，请明确发起新请求');
      }
    }
    if (_runs.length >= capacity) {
      final done = _runs.values.where((r) => !r.active).toList();
      if (done.isEmpty) {
        throw const AuthoringFailure('RUN_LIMIT', '运行已满，请查询现有请求');
      }
      final old = done.first;
      _runs.remove(old.runId);
      _expired.add(old.runId);
      _expired.add(old.requestId);
    }
    final id = 'run-$session-${++_serial}';
    final r = AuthoringRun(id, requestId?.isNotEmpty == true ? requestId! : id,
        signature, hash, now());
    _runs[id] = r;
    return (run: r, fresh: true);
  }

  Map<String, dynamic> query(String id, {int cursor = 0, int limit = 50}) {
    final r = find(id);
    if (r == null) {
      return {
        'runId': id,
        'state': _expired.contains(id)
            ? 'expired'
            : id.startsWith('run-') && !id.startsWith('run-$session-')
                ? 'service_restarted'
                : 'not_found',
        'report': null
      };
    }
    final start = cursor.clamp(0, r.logs.length);
    final end = (start + limit.clamp(1, 200)).clamp(start, r.logs.length);
    return {
      'runId': r.runId,
      'requestId': r.requestId,
      'contentHash': r.contentHash,
      'state': r.active ||
              ((r.report?['stages'] as Map?)?['preview'] as Map?)?['status'] ==
                  'running'
          ? 'running'
          : 'terminal',
      'report': r.report,
      'logs': r.logs.sublist(start, end),
      'count': end - start,
      'nextCursor': end < r.logs.length ? end : null,
      'truncated': r.logs.length >= 200
    };
  }
}
