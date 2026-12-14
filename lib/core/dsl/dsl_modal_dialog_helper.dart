import 'package:flutter/material.dart';
import 'dsl_host_bridge.dart';

typedef DslModalNestedRunner = Future<void> Function(
  List<Map<String, dynamic>> actions, {
  Map<String, dynamic>? extraForm,
  Map<String, dynamic>? extraEvent,
});

/// 三态 `openModal` 执行器：支持 `form`（表单）、`confirm`（确认框）、`select`（动态列表选择弹窗）
class DslModalDialogHelper {
  DslModalDialogHelper._();

  static Future<void> handleOpenModal({
    required BuildContext uiContext,
    required Map<String, dynamic> rawAct,
    required Map<String, dynamic> evaluatedAct,
    required DslModalNestedRunner runNested,
  }) async {
    final explicitMode = '${evaluatedAct['mode'] ?? ''}'.trim().toLowerCase();
    final hasOptions = evaluatedAct['options'] is List;
    final mode = explicitMode.isNotEmpty
        ? explicitMode
        : (hasOptions ? 'select' : (evaluatedAct['fields'] is List ? 'form' : 'confirm'));

    if (mode == 'select') {
      await _handleSelectModal(
        uiContext: uiContext,
        rawAct: rawAct,
        evaluatedAct: evaluatedAct,
        runNested: runNested,
      );
      return;
    }

    if (mode == 'confirm') {
      final confirmed = await _showConfirmDialog(uiContext, evaluatedAct);
      if (!confirmed || !uiContext.mounted) return;
      final followUps = _extractActionList(rawAct['onConfirm']) ?? _extractActionList(rawAct['onSubmit']);
      if (followUps != null && followUps.isNotEmpty) {
        await runNested(followUps);
      }
      return;
    }

    final modalForm = await DslHostBridge.showDslModal(uiContext, evaluatedAct);
    if (modalForm != null && uiContext.mounted) {
      final submitActs = _extractActionList(rawAct['onSubmit']);
      if (submitActs != null && submitActs.isNotEmpty) {
        await runNested(submitActs, extraForm: modalForm);
      }
    }
  }

  static Future<void> _handleSelectModal({
    required BuildContext uiContext,
    required Map<String, dynamic> rawAct,
    required Map<String, dynamic> evaluatedAct,
    required DslModalNestedRunner runNested,
  }) async {
    final title = '${evaluatedAct['title'] ?? '请选择'}';
    final message = '${evaluatedAct['message'] ?? ''}'.trim();
    final rawOptions = evaluatedAct['options'] is List ? (evaluatedAct['options'] as List) : const [];
    final normalized = <Map<String, dynamic>>[];
    for (var i = 0; i < rawOptions.length; i++) {
      final entry = rawOptions[i];
      if (entry is Map) {
        final map = Map<String, dynamic>.from(entry);
        normalized.add({
          ...map,
          'label': '${map['label'] ?? map['title'] ?? map['name'] ?? map['value'] ?? '选项 ${i + 1}'}',
          'value': '${map['value'] ?? map['url'] ?? map['id'] ?? map['label'] ?? ''}',
          'subtitle': '${map['subtitle'] ?? map['desc'] ?? ''}'.trim(),
          'badge': '${map['badge'] ?? ''}'.trim(),
        });
      } else if (entry != null) {
        final text = entry.toString();
        normalized.add({'label': text, 'value': text, 'subtitle': '', 'badge': ''});
      }
    }

    final selectedIndex = await showDialog<int>(
      context: uiContext,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 440,
            child: normalized.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      message.isNotEmpty ? message : '暂无可选项',
                      style: TextStyle(fontSize: 13.5, color: theme.hintColor),
                    ),
                  )
                : SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (message.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Text(message, style: TextStyle(fontSize: 13, color: theme.hintColor)),
                          ),
                        for (var i = 0; i < normalized.length; i++)
                          ListTile(
                            dense: true,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            title: Text(
                              normalized[i]['label'].toString(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                            subtitle: (normalized[i]['subtitle'] as String).isNotEmpty
                                ? Text(
                                    normalized[i]['subtitle'].toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12, color: theme.hintColor),
                                  )
                                : null,
                            trailing: (normalized[i]['badge'] as String).isNotEmpty
                                ? ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 120),
                                    child: Chip(
                                      label: Text(
                                        normalized[i]['badge'].toString(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 11),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  )
                                : const Icon(Icons.chevron_right_rounded, size: 18),
                            onTap: () => Navigator.of(ctx).pop(i),
                          ),
                      ],
                    ),
                  ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
          ],
        );
      },
    );

    if (selectedIndex == null || selectedIndex < 0 || selectedIndex >= normalized.length || !uiContext.mounted) {
      return;
    }
    final picked = normalized[selectedIndex];
    final selectActs = _extractActionList(rawAct['onSelect']) ?? _extractActionList(rawAct['onSubmit']);
    if (selectActs != null && selectActs.isNotEmpty) {
      await runNested(
        selectActs,
        extraEvent: {
          'value': picked['value'],
          'label': picked['label'],
          'item': picked,
          'index': selectedIndex,
        },
      );
    }
  }

  static Future<bool> _showConfirmDialog(BuildContext uiContext, Map<String, dynamic> act) async {
    final title = '${act['title'] ?? '确认操作'}';
    final message = '${act['message'] ?? ''}'.trim();
    final confirmLabel = '${act['confirmLabel'] ?? act['submitLabel'] ?? '确定'}';
    final cancelLabel = '${act['cancelLabel'] ?? '取消'}';
    final ok = await showDialog<bool>(
      context: uiContext,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        content: message.isNotEmpty ? Text(message, style: const TextStyle(fontSize: 13.5)) : null,
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(cancelLabel)),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(confirmLabel)),
        ],
      ),
    );
    return ok == true;
  }

  static List<Map<String, dynamic>>? _extractActionList(dynamic raw) {
    if (raw is! List) return null;
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }
}
