import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/rules/manual/developer_manual_models.dart';

/// 开发者手册单个章节渲染视图（支持表格、列表、警示框与一键复制代码块）
class DeveloperManualSectionView extends StatelessWidget {
  final ManualSection section;

  const DeveloperManualSectionView({super.key, required this.section});

  Future<void> _copy(BuildContext context, String label, String content) async {
    await Clipboard.setData(ClipboardData(text: content));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已复制：$label'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      elevation: 0,
      color: colors.surfaceContainerHighest.withOpacity(0.28),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Text(
                    section.title,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (section.badge != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: colors.primary.withOpacity(0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      section.badge!,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: colors.primary,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              section.summary,
              style: TextStyle(fontSize: 12.5, height: 1.45, color: theme.hintColor),
            ),
            if (section.callout != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: (section.isWarningCallout ? colors.error : colors.primary)
                      .withOpacity(0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: (section.isWarningCallout ? colors.error : colors.primary)
                        .withOpacity(0.28),
                  ),
                ),
                child: Text(
                  section.callout!,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: section.isWarningCallout
                        ? colors.error
                        : colors.onSurface,
                  ),
                ),
              ),
            ],
            if (section.rows.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (final row in section.rows)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: theme.dividerColor.withOpacity(0.18)),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(
                        row.name,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: colors.primary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        row.detail,
                        style: const TextStyle(fontSize: 12, height: 1.38),
                      ),
                      if (row.example != null && row.example!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        SelectableText(
                          row.example!,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            color: theme.hintColor,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
            if (section.bullets.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final b in section.bullets)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2.5),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('• ', style: TextStyle(color: colors.primary, fontWeight: FontWeight.bold)),
                      Expanded(child: Text(b, style: const TextStyle(fontSize: 12, height: 1.42))),
                    ],
                  ),
                ),
            ],
            for (final block in section.codeBlocks) ...[
              const SizedBox(height: 10),
              Container(
                decoration: BoxDecoration(
                  color: theme.brightness == Brightness.dark
                      ? Colors.black.withOpacity(0.38)
                      : colors.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: theme.dividerColor.withOpacity(0.24)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${block.label} (${block.language})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: theme.hintColor,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () => _copy(context, block.label, block.code),
                            icon: const Icon(Icons.copy_rounded, size: 14),
                            label: const Text('复制', style: TextStyle(fontSize: 11.5)),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.all(10),
                      child: SelectableText(
                        block.code,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
