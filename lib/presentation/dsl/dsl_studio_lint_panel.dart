import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/dsl/dsl_package_linter.dart';

/// Filterable diagnostic list panel for DeepPage DSL studio preview.
class DslStudioLintPanel extends StatefulWidget {
  final DslLintReport report;
  final ValueChanged<String>? onTapIssuePath;

  const DslStudioLintPanel({
    super.key,
    required this.report,
    this.onTapIssuePath,
  });

  @override
  State<DslStudioLintPanel> createState() => _DslStudioLintPanelState();
}

class _DslStudioLintPanelState extends State<DslStudioLintPanel> {
  DslLintSeverity? _filter;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = _filter == null
        ? widget.report.issues
        : widget.report.issues.where((e) => e.severity == _filter).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildFilterBar(scheme),
        const Divider(height: 1),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Text(
                    widget.report.issues.isEmpty ? '静态检查通过：0 错误，0 警告' : '当前筛选下无诊断条目',
                    style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(10),
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) => _buildIssueTile(context, items[index], scheme),
                ),
        ),
      ],
    );
  }

  Widget _buildFilterBar(ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Wrap(
        spacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ChoiceChip(
            label: Text('全部 (${widget.report.issues.length})'),
            selected: _filter == null,
            onSelected: (_) => setState(() => _filter = null),
          ),
          ChoiceChip(
            label: Text('错误 (${widget.report.errorCount})'),
            selected: _filter == DslLintSeverity.error,
            onSelected: (_) => setState(() => _filter = DslLintSeverity.error),
          ),
          ChoiceChip(
            label: Text('警告 (${widget.report.warningCount})'),
            selected: _filter == DslLintSeverity.warning,
            onSelected: (_) => setState(() => _filter = DslLintSeverity.warning),
          ),
        ],
      ),
    );
  }

  Widget _buildIssueTile(BuildContext context, DslLintIssue issue, ColorScheme scheme) {
    final accent = issue.isError ? scheme.error : Colors.orange.shade700;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () {
        widget.onTapIssuePath?.call(issue.path);
        Clipboard.setData(ClipboardData(text: issue.path));
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('已复制路径：${issue.path}')),
        );
      },
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: accent.withAlpha(18),
          border: Border.all(color: accent.withAlpha(80)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(issue.isError ? Icons.error_outline : Icons.warning_amber_rounded, size: 16, color: accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    issue.code,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: accent),
                  ),
                ),
                Text(issue.path, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
              ],
            ),
            const SizedBox(height: 4),
            Text(issue.message, style: const TextStyle(fontSize: 12.5)),
            if (issue.suggestion.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text('建议：${issue.suggestion}', style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
            ],
          ],
        ),
      ),
    );
  }
}
