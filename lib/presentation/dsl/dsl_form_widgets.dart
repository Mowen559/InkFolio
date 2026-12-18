import 'dart:async';
import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
export 'dsl_form_extra_widgets.dart';

typedef DslFormTrigger = void Function(List<Map<String, dynamic>> acts);

InputDecoration buildDslFieldDecoration(ThemeData theme, {String? placeholder}) {
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: theme.dividerColor.withOpacity(0.35)),
  );
  return InputDecoration(
    hintText: (placeholder == null || placeholder.isEmpty) ? null : placeholder,
    isDense: true,
    filled: true,
    fillColor: theme.colorScheme.surfaceContainerHighest.withOpacity(0.45),
    border: border,
    enabledBorder: border,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
  );
}

List<({String value, String label})> parseDslSelectOptions(dynamic rawOptions) {
  if (rawOptions is! List) return const [];
  final out = <({String value, String label})>[];
  for (final item in rawOptions) {
    if (item is Map) {
      final value = '${item['value'] ?? item['id'] ?? item['label'] ?? ''}'.trim();
      final label = '${item['label'] ?? item['title'] ?? item['name'] ?? value}'.trim();
      if (value.isNotEmpty || label.isNotEmpty) {
        out.add((value: value.isEmpty ? label : value, label: label.isEmpty ? value : label));
      }
    } else if (item != null) {
      final text = item.toString().trim();
      if (text.isNotEmpty) out.add((value: text, label: text));
    }
  }
  return out;
}

bool parseDslBoolValue(dynamic raw) {
  if (raw is bool) return raw;
  if (raw is num) return raw != 0;
  final s = raw?.toString().trim().toLowerCase() ?? '';
  return s == 'true' || s == '1' || s == 'yes' || s == 'on';
}

/// 通用 DSL `type: "Form"` 容器组件（含头部说明、子表单控件与高对比提交按钮）
class DslFormCard extends StatefulWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final List<Widget> children;
  final DslFormTrigger onTrigger;

  const DslFormCard({
    super.key,
    required this.node,
    required this.props,
    required this.children,
    required this.onTrigger,
  });

  @override
  State<DslFormCard> createState() => _DslFormCardState();
}

class _DslFormCardState extends State<DslFormCard> {
  bool _submitting = false;
  Timer? _cooldown;

  @override
  void dispose() {
    _cooldown?.cancel();
    super.dispose();
  }

  void _submit() {
    if (_submitting) return;
    final acts = widget.node.onSubmit.isNotEmpty ? widget.node.onSubmit : widget.node.onClick;
    if (acts.isEmpty) return;
    setState(() => _submitting = true);
    widget.onTrigger(acts);
    _cooldown?.cancel();
    _cooldown = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _submitting = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final title = '${widget.props['title'] ?? ''}'.trim();
    final subtitle = '${widget.props['subtitle'] ?? widget.props['description'] ?? ''}'.trim();
    final submitLabel = '${widget.props['submitLabel'] ?? '提交'}'.trim();
    final visibleChildren = widget.children.where((w) => w is! SizedBox).toList();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cs.primary.withOpacity(0.16)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(theme.brightness == Brightness.dark ? 0.18 : 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title.isNotEmpty || subtitle.isNotEmpty) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: cs.primary.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(Icons.tune_rounded, size: 17, color: cs.primary),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (title.isNotEmpty)
                        Text(
                          title,
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: cs.onSurface),
                        ),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Divider(height: 1, color: theme.dividerColor.withOpacity(0.25)),
            const SizedBox(height: 12),
          ],
          for (var i = 0; i < visibleChildren.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            visibleChildren[i],
          ],
          if (widget.node.onSubmit.isNotEmpty || widget.node.onClick.isNotEmpty) ...[
            const SizedBox(height: 16),
            SizedBox(
              height: 40,
              child: FilledButton.icon(
                onPressed: _submitting ? null : _submit,
                icon: const Icon(Icons.check_circle_outline_rounded, size: 17),
                label: Text(
                  submitLabel.isEmpty ? '提交' : submitLabel,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 通用 DSL `type: "Input"` 文本输入组件，双向同步至页面 `_form[field]`
class DslFormInput extends StatefulWidget {
  final String field;
  final String label;
  final String placeholder;
  final String initialValue;
  final String? controlledValue;
  final bool obscureText;
  final int maxLines;
  final int minLines;
  final void Function(String field, dynamic value)? onFormChanged;
  final ValueChanged<String>? onSubmitted;

  const DslFormInput({
    super.key,
    required this.field,
    required this.label,
    required this.placeholder,
    this.initialValue = '',
    this.controlledValue,
    this.obscureText = false,
    this.maxLines = 1,
    this.minLines = 1,
    this.onFormChanged,
    this.onSubmitted,
  });

  factory DslFormInput.fromProps({
    required String nodeId,
    required Map<String, dynamic> props,
    required Map<String, dynamic> form,
    void Function(String field, dynamic value)? onFormChanged,
    ValueChanged<String>? onSubmitted,
  }) {
    final field = '${props['field'] ?? nodeId}'.trim();
    final isMulti = props['multiline'] == true;
    final maxL = int.tryParse('${props['maxLines'] ?? ''}') ?? (isMulti ? 12 : 1);
    final minL = int.tryParse('${props['minLines'] ?? ''}') ?? (isMulti ? 8 : 1);
    final hasValue = props.containsKey('value') && props['value'] != null;
    final controlled = hasValue ? '${props['value']}' : null;
    return DslFormInput(
      field: field,
      label: '${props['label'] ?? ''}'.trim(),
      placeholder: '${props['placeholder'] ?? ''}'.trim(),
      initialValue: controlled ?? '${form[field] ?? props['defaultValue'] ?? ''}',
      controlledValue: controlled,
      obscureText: props['obscureText'] == true || props['type'] == 'password',
      maxLines: maxL < 1 ? 1 : maxL,
      minLines: minL < 1 ? 1 : (minL > maxL ? maxL : minL),
      onFormChanged: onFormChanged,
      onSubmitted: onSubmitted,
    );
  }

  @override
  State<DslFormInput> createState() => _DslFormInputState();
}

class _DslFormInputState extends State<DslFormInput> {
  late final TextEditingController _ctrl;
  final FocusNode _focusNode = FocusNode();
  String _lastEmitted = '';

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialValue);
    _lastEmitted = widget.initialValue;
  }

  @override
  void didUpdateWidget(covariant DslFormInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    final composingActive = _ctrl.value.composing.isValid && !_ctrl.value.composing.isCollapsed;
    if (composingActive) return;

    if (widget.controlledValue != null) {
      final next = widget.controlledValue!;
      if (next != oldWidget.controlledValue && next != _ctrl.text && (!_focusNode.hasFocus || next != _lastEmitted)) {
        _ctrl.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: next.length),
        );
        _lastEmitted = next;
      }
    } else if (!_focusNode.hasFocus &&
        widget.initialValue != oldWidget.initialValue &&
        widget.initialValue != _ctrl.text) {
      final next = widget.initialValue;
      _ctrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
      _lastEmitted = next;
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.label.isNotEmpty) ...[
          Text(widget.label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface)),
          const SizedBox(height: 6),
        ],
        TextField(
          controller: _ctrl,
          focusNode: _focusNode,
          obscureText: widget.obscureText,
          maxLines: widget.obscureText ? 1 : widget.maxLines,
          minLines: widget.obscureText ? 1 : widget.minLines,
          keyboardType: widget.maxLines > 1 ? TextInputType.multiline : TextInputType.text,
          textInputAction: widget.maxLines > 1 ? TextInputAction.newline : TextInputAction.go,
          onChanged: widget.field.isEmpty
              ? null
              : (v) {
                  _lastEmitted = v;
                  widget.onFormChanged?.call(widget.field, v);
                },
          onSubmitted: widget.onSubmitted,
          decoration: buildDslFieldDecoration(theme, placeholder: widget.placeholder),
        ),
      ],
    );
  }
}
