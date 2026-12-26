import 'package:flutter/material.dart';
import 'package:skeletonizer/skeletonizer.dart';
import '../../../domain/dsl/deep_page_models.dart';
import '../dsl_atomic_and_cards.dart';
import 'dsl_kit_archetype_scope.dart';
import 'dsl_kit_data_feedback.dart';
import 'dsl_kit_form_controls.dart';
import 'dsl_kit_nav_layout.dart';
import 'dsl_kit_oss_showcase.dart';
import 'dsl_kit_shadcn_controls.dart';

/// Flutter 原生通用 DSL 组件库统一分发入口（`Radio` / `Checkbox` / `Textarea` / `InputNumber` / `Rate` /
/// `Alert` / `Empty` / `Skeleton` / `Avatar` / `Breadcrumb` / `Divider` / `Collapse` / `Steps`）。
class DslUniversalKitDispatcher {
  DslUniversalKitDispatcher._();

  static Widget? buildIfMatched({
    required DeepNodeDefinition node,
    required Map<String, dynamic> props,
    required dynamic bound,
    required DslNodeBuilder buildChild,
    required DslActionCallback onTrigger,
    Map<String, dynamic>? item,
    int? index,
  }) {
    final acts = node.onChange.isNotEmpty ? node.onChange : node.onClick;
    switch (node.type) {
      case 'Radio':
        return DslKitRadioGroup(
          options: parseDslKitOptions(props['options']),
          value: '${bound ?? props['value'] ?? ''}',
          variant: (node.variant?.isNotEmpty == true) ? node.variant! : '${props['variant'] ?? 'default'}',
          disabled: props['disabled'] == true,
          onChanged: (val, label) => onTrigger(acts, item: item, index: index, event: {'value': val, 'label': label}),
        );

      case 'Checkbox':
        final rawVals = bound is List ? bound : (props['value'] is List ? props['value'] as List : const []);
        return DslKitCheckboxGroup(
          options: parseDslKitOptions(props['options']),
          values: rawVals.map((e) => '$e').toList(),
          variant: (node.variant?.isNotEmpty == true) ? node.variant! : '${props['variant'] ?? 'default'}',
          disabled: props['disabled'] == true,
          onChanged: (vals, toggled) => onTrigger(acts, item: item, index: index, event: {'value': vals, 'toggled': toggled}),
        );

      case 'Textarea':
        return DslKitTextarea(
          label: '${props['label'] ?? ''}',
          placeholder: '${props['placeholder'] ?? '请输入内容...'}',
          initialValue: '${bound ?? props['value'] ?? ''}',
          maxLines: (int.tryParse('${props['rows'] ?? props['maxLines'] ?? 4}') ?? 4).clamp(2, 12),
          maxLength: int.tryParse('${props['maxLength'] ?? ''}'),
          disabled: props['disabled'] == true,
          onChanged: (val) => onTrigger(node.onChange, item: item, index: index, event: {'value': val}),
        );

      case 'InputNumber':
        final val = num.tryParse('${bound ?? props['value'] ?? 0}') ?? 0;
        final min = num.tryParse('${props['min'] ?? 0}') ?? 0;
        final max = num.tryParse('${props['max'] ?? 999}') ?? 999;
        final step = num.tryParse('${props['step'] ?? 1}') ?? 1;
        return DslKitInputNumber(
          value: val.clamp(min, max),
          min: min,
          max: max,
          step: step > 0 ? step : 1,
          disabled: props['disabled'] == true,
          onChanged: (next) => onTrigger(acts, item: item, index: index, event: {'value': next}),
        );

      case 'Rate':
        return DslKitRate(
          value: double.tryParse('${bound ?? props['value'] ?? 0}') ?? 0,
          max: (int.tryParse('${props['max'] ?? 5}') ?? 5).clamp(3, 10),
          readonly: props['readonly'] == true || props['disabled'] == true,
          showScore: props['showScore'] != false,
          onChanged: (next) => onTrigger(acts, item: item, index: index, event: {'value': next}),
        );

      case 'Alert':
        return DslKitAlert(
          title: '${props['title'] ?? props['text'] ?? '提示'}',
          description: '${props['description'] ?? props['message'] ?? ''}',
          tone: '${props['tone'] ?? props['type'] ?? 'info'}',
          closable: props['closable'] == true,
          onClose: node.onClick.isNotEmpty ? () => onTrigger(node.onClick, item: item, index: index) : null,
        );

      case 'Empty':
        return DslKitEmpty(
          title: '${props['title'] ?? '暂无数据'}',
          description: '${props['description'] ?? ''}',
          actionLabel: '${props['actionLabel'] ?? ''}',
          onAction: node.onClick.isNotEmpty ? () => onTrigger(node.onClick, item: item, index: index) : null,
        );

      case 'Skeleton':
        if (node.children.isNotEmpty) {
          return Skeletonizer(
            enabled: props['loading'] != false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final c in node.children) buildChild(c, item: item, index: index),
              ],
            ),
          );
        }
        return DslKitSkeleton(
          variant: (node.variant?.isNotEmpty == true) ? node.variant! : '${props['variant'] ?? 'card'}',
          count: (int.tryParse('${props['count'] ?? 3}') ?? 3).clamp(1, 8),
        );

      case 'DatePicker':
        final rawDate = '${bound ?? props['value'] ?? ''}'.trim();
        return DslKitDatePicker(
          placeholder: '${props['placeholder'] ?? '选择日期'}',
          initialDate: rawDate.isNotEmpty ? DateTime.tryParse(rawDate) : null,
          onChanged: (iso) => onTrigger(acts, item: item, index: index, event: {'value': iso}),
        );

      case 'Tooltip':
        return DslKitTooltip(
          message: '${props['message'] ?? props['text'] ?? '提示信息'}',
          child: node.children.isNotEmpty
              ? buildChild(node.children.first, item: item, index: index)
              : Text('${props['label'] ?? '悬停查看提示'}'),
        );

      case 'Popover':
        return DslKitPopover(
          triggerLabel: '${props['triggerLabel'] ?? props['label'] ?? '打开浮层'}',
          title: '${props['title'] ?? ''}',
          content: node.children.isNotEmpty
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [for (final c in node.children) buildChild(c, item: item, index: index)],
                )
              : Text('${props['description'] ?? props['text'] ?? ''}'),
        );

      case 'Dialog':
        return DslKitDialogTrigger(
          triggerLabel: '${props['triggerLabel'] ?? props['label'] ?? '打开对话框'}',
          title: '${props['title'] ?? '提示'}',
          description: '${props['description'] ?? ''}',
          content: node.children.isNotEmpty
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [for (final c in node.children) buildChild(c, item: item, index: index)],
                )
              : null,
        );

      case 'Avatar':
        return DslKitAvatar(
          name: '${props['name'] ?? props['title'] ?? '?'}',
          imageUrl: '${props['src'] ?? props['url'] ?? props['image'] ?? ''}',
          size: '${props['size'] ?? 'md'}',
          rounded: props['shape'] == 'rounded' || props['shape'] == 'square',
          online: props['online'] == true,
        );

      case 'Breadcrumb':
        final raw = props['items'] is List ? props['items'] as List : const [];
        final crumbs = raw.whereType<Map>().map((m) {
          final label = '${m['label'] ?? m['title'] ?? m['value'] ?? ''}';
          final value = '${m['value'] ?? m['id'] ?? label}';
          return (label: label, value: value);
        }).toList(growable: false);
        return DslKitBreadcrumb(
          items: crumbs,
          separator: '${props['separator'] ?? '/'}',
          onTap: (val, idx) => onTrigger(node.onClick, item: item, index: idx, event: {'value': val, 'index': idx}),
        );

      case 'Divider':
        return DslKitDivider(
          label: '${props['label'] ?? props['text'] ?? ''}',
          align: '${props['align'] ?? 'center'}',
        );

      case 'Collapse':
        return DslKitCollapse(
          title: '${props['title'] ?? '展开详情'}',
          subtitle: '${props['subtitle'] ?? ''}',
          defaultExpanded: props['expanded'] == true || props['defaultExpanded'] == true,
          child: node.children.isEmpty
              ? const SizedBox.shrink()
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final c in node.children) buildChild(c, item: item, index: index),
                  ],
                ),
        );

      case 'Steps':
        final raw = props['items'] is List ? props['items'] as List : const [];
        final steps = raw.whereType<Map>().map((m) => (
          title: '${m['title'] ?? m['label'] ?? ''}',
          desc: '${m['description'] ?? m['desc'] ?? ''}',
        )).toList(growable: false);
        return DslKitSteps(
          steps: steps,
          activeIndex: (int.tryParse('${bound ?? props['active'] ?? 0}') ?? 0).clamp(0, 20),
        );

      case 'OssShowcase':
        return DslKitOssShowcase(
          initialLibrary: '${bound ?? props['library'] ?? 'shadcn'}'.trim(),
          initialDark: props['dark'] != false,
        );

      case 'ThemeSandbox':
        final arch = '${bound ?? props['archetype'] ?? 'glass'}'.trim();
        final (_, tokens, _) = DslKitArchetypeScope.resolve(arch);
        return ClipRRect(
          borderRadius: BorderRadius.circular(tokens.radiusLg),
          child: DslKitArchetypeScope(
            archetype: arch,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(tokens.radiusLg),
                border: Border.all(color: tokens.borderSubtle, width: 0.9),
              ),
              child: node.children.isEmpty
                  ? const SizedBox.shrink()
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < node.children.length; i++) ...[
                          if (i > 0) const SizedBox(height: 12),
                          buildChild(node.children[i], item: item, index: index),
                        ],
                      ],
                    ),
            ),
          ),
        );

      default:
        return null;
    }
  }
}
