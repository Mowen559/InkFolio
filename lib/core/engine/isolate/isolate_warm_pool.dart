import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'package:flutter/foundation.dart';
import '../../../domain/models/rule.dart';
import 'isolate_assets_and_storage.dart';

/// 可复用的温热 QuickJS Worker Isolate 槽位
class WarmWorkerSlot {
  WarmWorkerSlot({
    required this.signature,
    required this.isolate,
    required this.messages,
    required this.replies,
  });

  final String signature;
  final Isolate isolate;
  final ReceivePort messages;
  final Directory replies;
  SendPort? commands;
  void Function(dynamic message)? onMessage;
  void Function()? onUnexpectedExit;
  bool disposed = false;
  Timer? _idleTimer;
  Map<String, String> lastPushedVars = <String, String>{};
  int lastWriteRevision = -1;

  void attachMessageLoop() {
    messages.listen((dynamic message) {
      final handler = onMessage;
      if (handler != null) {
        handler(message);
        return;
      }
      if (message == null || message is List) {
        onUnexpectedExit?.call();
      }
    });
  }

  void cancelIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = null;
  }

  void terminate() {
    if (disposed) return;
    disposed = true;
    cancelIdleTimer();
    onMessage = null;
    onUnexpectedExit = null;
    try {
      File('${replies.path}${Platform.pathSeparator}__cancelled__').writeAsStringSync('');
    } catch (_) {}
    try {
      commands?.send(('dispose', const <Object?>[]));
    } catch (_) {}
    final iso = isolate;
    Timer(const Duration(milliseconds: 350), () {
      try {
        iso.kill(priority: Isolate.beforeNextEvent);
      } catch (_) {}
    });
    messages.close();
    unawaited(IsolateAssetsAndStorage.removeRepliesDirectory(replies));
  }
}

/// 面向规则作用域的 QuickJS 温热 Isolate 复用池
///
/// 按规则指纹隔离缓存最多 3 个空载会话，避免二次扫描/多选/子页返回时冷启 QuickJS 与重复加载 600KB+ 垫片。
class HikerIsolateWarmPool {
  HikerIsolateWarmPool._();

  static final HikerIsolateWarmPool instance = HikerIsolateWarmPool._();
  static const int _maxIdleSlots = 8;
  static const Duration _idleTtl = Duration(seconds: 60);

  final Queue<WarmWorkerSlot> _idleQueue = Queue<WarmWorkerSlot>();

  static String computeSignature(HikerRule rule, String? ruleFilesDirectory) {
    return '${rule.id}|${rule.title}|${rule.version}|${rule.url.hashCode}|'
        '${rule.preRule.hashCode}|${rule.pages.hashCode}|${ruleFilesDirectory ?? ''}';
  }

  WarmWorkerSlot? acquire(String signature) {
    final iterator = _idleQueue.toList().reversed;
    for (final slot in iterator) {
      if (slot.signature == signature && !slot.disposed && slot.commands != null) {
        _idleQueue.remove(slot);
        slot.cancelIdleTimer();
        slot.onUnexpectedExit = null;
        return slot;
      }
    }
    return null;
  }

  void release(WarmWorkerSlot slot) {
    if (slot.disposed || slot.commands == null) {
      slot.terminate();
      return;
    }
    _idleQueue.remove(slot);
    slot.onMessage = null;
    slot.onUnexpectedExit = () => _evictAndTerminate(slot);
    slot.cancelIdleTimer();
    slot._idleTimer = Timer(_idleTtl, () => _evictAndTerminate(slot));

    while (_idleQueue.length >= _maxIdleSlots) {
      final oldest = _idleQueue.removeFirst();
      oldest.terminate();
    }
    _idleQueue.addLast(slot);
  }

  void invalidateRule(String ruleTitle) {
    final targetPrefix = '|$ruleTitle|';
    final toRemove = _idleQueue.where((s) => s.signature.contains(targetPrefix)).toList();
    for (final slot in toRemove) {
      _idleQueue.remove(slot);
      slot.terminate();
    }
  }

  void clear() {
    while (_idleQueue.isNotEmpty) {
      _idleQueue.removeFirst().terminate();
    }
  }

  void _evictAndTerminate(WarmWorkerSlot slot) {
    _idleQueue.remove(slot);
    slot.terminate();
  }

  @visibleForTesting
  int get debugIdleCount => _idleQueue.length;
}
