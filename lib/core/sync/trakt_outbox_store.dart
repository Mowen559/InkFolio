import 'dart:convert';
import 'package:synchronized/synchronized.dart';
import '../database/app_database.dart';
import 'trakt_models.dart';

/// Durable atomic Trakt outbox backed by AppDatabase variables.
/// Never overwrites corrupted queue JSON with an empty list.
class TraktOutboxStore {
  static const String outboxStorageKey = 'trakt_outbox_v1';
  static const String sessionStorageKey = 'trakt_session_v1';

  final Lock _lock = Lock();
  final Future<String?> Function(String key) _reader;
  final Future<void> Function(String key, String value) _writer;
  final Future<void> Function(String key) _cleaner;

  TraktOutboxStore({
    Future<String?> Function(String key)? reader,
    Future<void> Function(String key, String value)? writer,
    Future<void> Function(String key)? cleaner,
  })  : _reader = reader ?? ((k) => AppDatabase.instance.getVar(k)),
        _writer = writer ?? ((k, v) => AppDatabase.instance.putVar(k, v)),
        _cleaner = cleaner ?? ((k) => AppDatabase.instance.clearVar(k));

  Future<List<TraktWatchedOp>> readAll() async {
    return _lock.synchronized(() => _readUnlocked());
  }

  Future<List<TraktWatchedOp>> _readUnlocked() async {
    final raw = await _reader(outboxStorageKey);
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        throw const FormatException('outbox root is not a list');
      }
      final ids = <String>{};
      final ops = <TraktWatchedOp>[];
      for (final item in decoded) {
        if (item is! Map) throw const FormatException('outbox row is not an object');
        final op = TraktWatchedOp.fromJson(Map<String, dynamic>.from(item));
        if (!ids.add(op.id)) throw const FormatException('duplicate outbox id');
        ops.add(op);
      }
      return ops;
    } catch (_) {
      throw const TraktSyncException(
        0,
        '本机 Trakt 同步队列无法读取，已停止同步并保留原数据',
      );
    }
  }

  Future<void> _writeUnlocked(List<TraktWatchedOp> ops) async {
    if (ops.isEmpty) {
      await _cleaner(outboxStorageKey);
      return;
    }
    await _writer(
      outboxStorageKey,
      jsonEncode(ops.map((e) => e.toJson()).toList()),
    );
  }

  Future<bool> enqueue(TraktWatchedOp op) async {
    return _lock.synchronized(() async {
      final ops = List<TraktWatchedOp>.from(await _readUnlocked());
      if (ops.any((existing) => existing.key == op.key)) return false;
      ops.add(op);
      await _writeUnlocked(ops);
      return true;
    });
  }

  /// Marks operation as verify=true on disk before sending HTTP request.
  /// If interrupted, the next sync checks remote watched state first.
  Future<TraktWatchedOp?> claimForSend(String id, int nowMs) async {
    return _lock.synchronized(() async {
      final ops = List<TraktWatchedOp>.from(await _readUnlocked());
      final idx = ops.indexWhere((e) => e.id == id);
      if (idx == -1 || ops[idx].verify) return null;
      final claimed = ops[idx].copyWith(
        verify: true,
        submittedAtMs: nowMs,
        attempts: ops[idx].attempts + 1,
      );
      ops[idx] = claimed;
      await _writeUnlocked(ops);
      return claimed;
    });
  }

  Future<void> markCompleted(String id) async {
    await _lock.synchronized(() async {
      final ops = await _readUnlocked();
      final next = ops.where((e) => e.id != id).toList();
      if (next.length != ops.length) {
        await _writeUnlocked(next);
      }
    });
  }

  Future<void> releaseForRetry(String id, String error) async {
    await _lock.synchronized(() async {
      final ops = List<TraktWatchedOp>.from(await _readUnlocked());
      final idx = ops.indexWhere((e) => e.id == id);
      if (idx == -1) return;
      ops[idx] = ops[idx].copyWith(verify: false, lastError: error);
      await _writeUnlocked(ops);
    });
  }

  Future<void> clearAll() async {
    await _lock.synchronized(() => _cleaner(outboxStorageKey));
  }

  Future<TraktSession?> loadSession() async {
    final raw = await _reader(sessionStorageKey);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final session = TraktSession.fromJson(Map<String, dynamic>.from(decoded));
        return session.isValid ? session : null;
      }
    } catch (_) {}
    return null;
  }

  Future<void> saveSession(TraktSession session) async {
    await _writer(sessionStorageKey, jsonEncode(session.toJson()));
  }

  Future<void> clearSession() async {
    await _cleaner(sessionStorageKey);
  }
}
