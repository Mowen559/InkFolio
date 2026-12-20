import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dsl_form_widgets.dart';

/// 通用 DSL `type: "Select"` 下拉选择组件，双向同步 `_form[field]` 并触发 `onChange`
class DslFormSelect extends StatefulWidget {
  final String field;
  final String label;
  final String placeholder;
  final List<({String value, String label})> options;
  final String? selectedValue;
  final void Function(String field, dynamic value)? onFormChanged;
  final void Function(String value, String label)? onChanged;

  const DslFormSelect({
    super.key,
    required this.field,
    required this.label,
    required this.placeholder,
    required this.options,
    this.selectedValue,
    this.onFormChanged,
    this.onChanged,
  });

  factory DslFormSelect.fromProps({
    required String nodeId,
    required Map<String, dynamic> props,
    required Map<String, dynamic> form,
    void Function(String field, dynamic value)? onFormChanged,
    void Function(String value, String label)? onChanged,
  }) {
    final field = '${props['field'] ?? nodeId}'.trim();
    final options = parseDslSelectOptions(props['options']);
    final raw = props['value'] ?? form[field] ?? props['defaultValue'];
    final current = raw?.toString().trim();
    final matched = (current != null && options.any((o) => o.value == current))
        ? current
        : (options.isNotEmpty ? options.first.value : null);
    return DslFormSelect(
      field: field,
      label: '${props['label'] ?? ''}'.trim(),
      placeholder: '${props['placeholder'] ?? '请选择'}'.trim(),
      options: options,
      selectedValue: matched,
      onFormChanged: onFormChanged,
      onChanged: onChanged,
    );
  }

  @override
  State<DslFormSelect> createState() => _DslFormSelectState();
}

class _DslFormSelectState extends State<DslFormSelect> {
  String? _value;

  @override
  void initState() {
    super.initState();
    _value = widget.selectedValue;
  }

  @override
  void didUpdateWidget(covariant DslFormSelect oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedValue != oldWidget.selectedValue) {
      _value = widget.selectedValue;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.label.isNotEmpty) ...[
          Text(widget.label,
              style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.onSurface)),
          const SizedBox(height: 6),
        ],
        DropdownButtonFormField<String>(
          value: widget.options.any((o) => o.value == _value) ? _value : null,
          isExpanded: true,
          decoration:
              buildDslFieldDecoration(theme, placeholder: widget.placeholder),
          items: [
            for (final opt in widget.options)
              DropdownMenuItem<String>(
                value: opt.value,
                child: Text(opt.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5)),
              ),
          ],
          onChanged: (next) {
            if (next == null) return;
            setState(() => _value = next);
            if (widget.field.isNotEmpty)
              widget.onFormChanged?.call(widget.field, next);
            final label = widget.options
                .firstWhere((o) => o.value == next,
                    orElse: () => (value: next, label: next))
                .label;
            widget.onChanged?.call(next, label);
          },
        ),
      ],
    );
  }
}

/// 通用 DSL `type: "Switch"` 布尔开关控件，双向同步 `_form[field]` 并触发 `onChange`
class DslFormSwitch extends StatefulWidget {
  final String field;
  final String label;
  final String description;
  final bool value;
  final void Function(String field, dynamic value)? onFormChanged;
  final ValueChanged<bool>? onChanged;

  const DslFormSwitch({
    super.key,
    required this.field,
    required this.label,
    required this.description,
    required this.value,
    this.onFormChanged,
    this.onChanged,
  });

  factory DslFormSwitch.fromProps({
    required String nodeId,
    required Map<String, dynamic> props,
    required Map<String, dynamic> form,
    void Function(String field, dynamic value)? onFormChanged,
    ValueChanged<bool>? onChanged,
  }) {
    final field = '${props['field'] ?? nodeId}'.trim();
    final hasExplicit = props.containsKey('value') && props['value'] != null;
    final val = hasExplicit
        ? parseDslBoolValue(props['value'])
        : (form.containsKey(field)
            ? parseDslBoolValue(form[field])
            : parseDslBoolValue(props['defaultValue']));
    return DslFormSwitch(
      field: field,
      label: '${props['label'] ?? ''}'.trim(),
      description: '${props['description'] ?? props['subtitle'] ?? ''}'.trim(),
      value: val,
      onFormChanged: onFormChanged,
      onChanged: onChanged,
    );
  }

  @override
  State<DslFormSwitch> createState() => _DslFormSwitchState();
}

class _DslFormSwitchState extends State<DslFormSwitch> {
  late bool _checked;

  @override
  void initState() {
    super.initState();
    _checked = widget.value;
  }

  @override
  void didUpdateWidget(covariant DslFormSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) {
      _checked = widget.value;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.32),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withOpacity(0.28)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.label.isEmpty ? widget.field : widget.label,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface),
                ),
                if (widget.description.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(widget.description,
                      style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                ],
              ],
            ),
          ),
          Switch(
            value: _checked,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onChanged: (next) {
              setState(() => _checked = next);
              if (widget.field.isNotEmpty)
                widget.onFormChanged?.call(widget.field, next);
              widget.onChanged?.call(next);
            },
          ),
        ],
      ),
    );
  }
}

/// 通用 DSL `type: "RichText"` 富文本/代码片段展示卡（内置一键复制）
class DslRichTextCard extends StatelessWidget {
  final String title;
  final String text;

  const DslRichTextCard({super.key, required this.title, required this.text});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final cleanText = text.trim();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withOpacity(0.36),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.dividerColor.withOpacity(0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title.trim().isNotEmpty || cleanText.isNotEmpty)
            Row(
              children: [
                Expanded(
                  child: Text(
                    title.trim().isEmpty ? '详情说明' : title.trim(),
                    style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface),
                  ),
                ),
                if (cleanText.isNotEmpty)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      minimumSize: const Size(0, 28),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 14),
                    label: const Text('复制', style: TextStyle(fontSize: 11.5)),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: cleanText));
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        const SnackBar(
                            content: Text('已复制到剪贴板'),
                            duration: Duration(seconds: 2)),
                      );
                    },
                  ),
              ],
            ),
          if (cleanText.isNotEmpty) ...[
            const SizedBox(height: 8),
            SelectableText(
              cleanText,
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                fontFamily: cleanText.startsWith('{') ? 'monospace' : null,
                color: cs.onSurface.withOpacity(0.88),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
