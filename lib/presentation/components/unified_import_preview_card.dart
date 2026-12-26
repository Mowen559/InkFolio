import 'package:flutter/material.dart';
import '../../core/import/unified_import_models.dart';
import '../theme/deep_ui_primitives.dart';
import '../theme/deep_ui_tokens.dart';

/// 统一智能导入预检结果卡片（含置信度徽章、探测指示、备注/分组展开与类型切换）。
class UnifiedImportPreviewCard extends StatelessWidget {
  final UnifiedImportPlan plan;
  final UnifiedImportKind activeKind;
  final bool probing;
  final bool confirmedBackup;
  final bool showMetaEditor;
  final bool showOverridePicker;
  final TextEditingController titleController;
  final TextEditingController groupController;
  final List<String> groupSuggestions;
  final VoidCallback onToggleMetaEditor;
  final VoidCallback onToggleOverridePicker;
  final ValueChanged<bool> onConfirmedBackupChanged;
  final ValueChanged<String> onPickGroup;
  final ValueChanged<UnifiedImportKind> onSelectOverride;

  const UnifiedImportPreviewCard({
    super.key,
    required this.plan,
    required this.activeKind,
    required this.probing,
    required this.confirmedBackup,
    required this.showMetaEditor,
    required this.showOverridePicker,
    required this.titleController,
    required this.groupController,
    required this.groupSuggestions,
    required this.onToggleMetaEditor,
    required this.onToggleOverridePicker,
    required this.onConfirmedBackupChanged,
    required this.onPickGroup,
    required this.onSelectOverride,
  });

  @override
  Widget build(BuildContext context) {
    final t = DeepUiTokens.of(context);
    final danger = activeKind.isDestructive;
    final isCapBase = activeKind == UnifiedImportKind.capabilityBase;
    final tone = danger
        ? Colors.red.shade600
        : (isCapBase ? Colors.deepPurple.shade500 : t.accent);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tone.withOpacity(t.brightness == Brightness.dark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(t.radiusCard),
        border: Border.all(color: tone.withOpacity(0.35), width: 0.9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SharedStatusPill(
                label: probing
                    ? '探测中 · ${activeKind.label}'
                    : '${plan.statusLabel} · ${activeKind.label}',
                color: tone,
                filled: danger,
              ),
              if (probing) ...[
                const SizedBox(width: 6),
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.6, color: tone),
                ),
              ],
              const Spacer(),
              if (!danger &&
                  (activeKind.supportsCustomTitle ||
                      activeKind.supportsCustomGroup)) ...[
                InkWell(
                  onTap: onToggleMetaEditor,
                  child: Text(
                    showMetaEditor ? '收起' : '改名 / 分组',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: tone,
                    ),
                  ),
                ),
                if (plan.allowedOverrides.isNotEmpty) const SizedBox(width: 12),
              ],
              if (plan.allowedOverrides.isNotEmpty)
                InkWell(
                  onTap: onToggleOverridePicker,
                  child: Text(
                    showOverridePicker ? '收起' : '切换类型',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: tone,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(plan.title, style: DeepTypography.title(t, size: 13.5)),
          const SizedBox(height: 2),
          Text(
            danger ? '将恢复或合并本地数据，请确认后再继续。' : plan.summary,
            style: DeepTypography.caption(t, color: danger ? tone : t.textSecondary),
          ),
          if (danger) ...[
            const SizedBox(height: 6),
            CheckboxListTile(
              value: confirmedBackup,
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('我已知晓将覆盖或合并本地数据', style: TextStyle(fontSize: 12)),
              onChanged: (v) => onConfirmedBackupChanged(v ?? false),
            ),
          ],
          if (showMetaEditor && !danger) ...[
            const SizedBox(height: 10),
            if (activeKind.supportsCustomTitle)
              TextField(
                controller: titleController,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: activeKind == UnifiedImportKind.skinPackage
                      ? '皮肤名称（选填）'
                      : '备注名称（选填）',
                  hintText: plan.title,
                ),
              ),
            if (activeKind.supportsCustomGroup) ...[
              if (activeKind.supportsCustomTitle) const SizedBox(height: 8),
              TextField(
                controller: groupController,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: '所属分组（选填）',
                  hintText: '留空自动归类',
                ),
              ),
              if (groupSuggestions.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final g in groupSuggestions)
                      SharedStatusPill(
                        label: g,
                        filled: groupController.text.trim() == g,
                        color: groupController.text.trim() == g
                            ? t.accent
                            : t.textSecondary,
                        onTap: () => onPickGroup(g),
                      ),
                  ],
                ),
              ],
            ],
          ],
          if (showOverridePicker && plan.allowedOverrides.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final opt in plan.allowedOverrides)
                  SharedStatusPill(
                    label: opt.label,
                    filled: opt == activeKind,
                    color: opt == activeKind ? t.accent : t.textSecondary,
                    onTap: () => onSelectOverride(opt),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
