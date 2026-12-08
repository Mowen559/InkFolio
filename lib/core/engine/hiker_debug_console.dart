import 'dart:collection';
import '../rules/authoring/authoring_run_context.dart';
import 'package:flutter/foundation.dart';

/// 单条规则调试日志记录
class HikerDebugLogEntry {
  final DateTime timestamp;
  final String ruleTitle;
  final String level; // 'info' | 'warn' | 'error'
  final String message;
  final String? runId;
  final String? caseId;

  const HikerDebugLogEntry({
    required this.timestamp,
    required this.ruleTitle,
    required this.level,
    required this.message,
    this.runId,
    this.caseId,
  });

  String formatLine() {
    final hh = timestamp.hour.toString().padLeft(2, '0');
    final mm = timestamp.minute.toString().padLeft(2, '0');
    final ss = timestamp.second.toString().padLeft(2, '0');
    return '[$hh:$mm:$ss][$level][$ruleTitle] $message';
  }
}

/// 海阔视界规则运行时环形调试日志控制台 (对齐原生调试日志面板)
class HikerDebugConsole extends ChangeNotifier {
  HikerDebugConsole._();
  static final HikerDebugConsole instance = HikerDebugConsole._();

  static const int maxEntries = 300;
  final ListQueue<HikerDebugLogEntry> _entries = ListQueue();

  List<HikerDebugLogEntry> get entries => List.unmodifiable(_entries);

  void record({
    required String ruleTitle,
    required String message,
    String level = 'info',
  }) {
    final context = AuthoringRunContext.current;
    if (context != null && !context.active) return;
    final trimmed = message.trim();
    if (trimmed.isEmpty) return;
    context?.onLog({
      'timestamp': DateTime.now().toIso8601String(),
      'ruleTitle': ruleTitle,
      'level': level,
      'message': trimmed,
      'caseId': context.caseId,
    });
    _entries.addLast(HikerDebugLogEntry(
      timestamp: DateTime.now(),
      ruleTitle: ruleTitle,
      level: level,
      message: trimmed,
      runId: context?.runId,
      caseId: context?.caseId,
    ));
    while (_entries.length > maxEntries) {
      _entries.removeFirst();
    }
    notifyListeners();
  }

  void clear() {
    _entries.clear();
    notifyListeners();
  }

  String exportText({String? ruleTitle}) {
    final list = ruleTitle == null ? _entries : _entries.where((e) => e.ruleTitle == ruleTitle);
    return list.map((e) => e.formatLine()).join('\n');
  }
}
