import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 轻量级规则执行与网络诊断环形日志服务 (RuleExecutionDiagnostics)
///
/// 专职在真机无电脑现场采集最近 80 条关键执行/网络/报错轨迹，
/// 当任意机型或小程序出现“无数据/异常”时支持一键查看与复制诊断信息。
class RuleExecutionDiagnostics {
  RuleExecutionDiagnostics._();

  static const int maxEntries = 80;
  static final List<DiagnosticLogEntry> _entries = [];

  static List<DiagnosticLogEntry> get entries => List.unmodifiable(_entries);

  static void record({
    required String category,
    required String message,
    String? ruleTitle,
    bool isError = false,
  }) {
    final cleanMsg = message.trim();
    if (cleanMsg.isEmpty) return;
    _entries.add(DiagnosticLogEntry(
      timestamp: DateTime.now(),
      category: category,
      ruleTitle: ruleTitle?.trim(),
      message: cleanMsg.length > 500 ? '${cleanMsg.substring(0, 500)}…' : cleanMsg,
      isError: isError,
    ));
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
  }

  static void clear() => _entries.clear();

  static String exportPlainText({String? ruleTitle}) {
    final list = _filtered(ruleTitle);
    if (list.isEmpty) return '暂无规则执行或网络诊断记录';
    return list.map((e) => e.formatLine()).join('\n');
  }

  static List<DiagnosticLogEntry> _filtered(String? ruleTitle) {
    final target = ruleTitle?.trim();
    if (target == null || target.isEmpty) return _entries.reversed.toList();
    final matched = _entries.where((e) => e.ruleTitle == null || e.ruleTitle!.isEmpty || e.ruleTitle == target).toList();
    return (matched.isNotEmpty ? matched : _entries).reversed.toList();
  }

  /// 弹出诊断日志底板（支持按当前规则查看、清空与一键复制）
  static Future<void> showSheet(BuildContext context, {String? ruleTitle}) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) {
        final theme = Theme.of(sheetCtx);
        final list = _filtered(ruleTitle);
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.of(sheetCtx).size.height * 0.68,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
                  child: Row(
                    children: [
                      const Icon(Icons.bug_report_outlined, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          ruleTitle != null && ruleTitle.isNotEmpty
                              ? '执行诊断日志 · $ruleTitle'
                              : '规则执行与网络诊断日志',
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: exportPlainText(ruleTitle: ruleTitle)),
                          );
                          if (sheetCtx.mounted) {
                            ScaffoldMessenger.of(sheetCtx).showSnackBar(
                              const SnackBar(content: Text('诊断日志已复制到剪贴板')),
                            );
                          }
                        },
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text('复制'),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: list.isEmpty
                      ? Center(
                          child: Text(
                            '暂无异常或网络诊断记录',
                            style: TextStyle(color: theme.hintColor, fontSize: 13),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(14),
                          itemCount: list.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, index) {
                            final item = list[index];
                            return Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: item.isError
                                    ? Colors.red.withOpacity(0.08)
                                    : theme.colorScheme.surfaceContainerHighest.withOpacity(0.45),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: item.isError
                                      ? Colors.red.withOpacity(0.30)
                                      : theme.dividerColor.withOpacity(0.14),
                                ),
                              ),
                              child: SelectableText(
                                item.formatLine(),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  height: 1.38,
                                  fontFamily: 'monospace',
                                  color: item.isError ? Colors.red.shade300 : theme.textTheme.bodyMedium?.color,
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class DiagnosticLogEntry {
  final DateTime timestamp;
  final String category;
  final String? ruleTitle;
  final String message;
  final bool isError;

  const DiagnosticLogEntry({
    required this.timestamp,
    required this.category,
    required this.ruleTitle,
    required this.message,
    required this.isError,
  });

  String formatLine() {
    final hh = timestamp.hour.toString().padLeft(2, '0');
    final mm = timestamp.minute.toString().padLeft(2, '0');
    final ss = timestamp.second.toString().padLeft(2, '0');
    final tag = (ruleTitle != null && ruleTitle!.isNotEmpty) ? '[$category][$ruleTitle]' : '[$category]';
    return '$hh:$mm:$ss $tag $message';
  }
}
