import 'dart:async';
import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';

typedef DslFormTrigger = void Function(List<Map<String, dynamic>> acts);

/// 通用 DSL `type: "Form"` 容器组件（含提交按钮与子输入项列表）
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
    final title = '${widget.props['title'] ?? ''}'.trim();
    final submitLabel = '${widget.props['submitLabel'] ?? '提交'}'.trim();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.dividerColor.withOpacity(0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title.isNotEmpty) ...[
            Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
            const SizedBox(height: 12),
          ],
          for (var i = 0; i < widget.children.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            widget.children[i],
          ],
          if (widget.node.onSubmit.isNotEmpty || widget.node.onClick.isNotEmpty) ...[
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: _submitting ? null : _submit,
                child: Text(submitLabel.isEmpty ? '提交' : submitLabel),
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

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialValue);
  }

  @override
  void didUpdateWidget(covariant DslFormInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controlledValue != null &&
        widget.controlledValue != oldWidget.controlledValue &&
        widget.controlledValue != _ctrl.text) {
      _ctrl.text = widget.controlledValue!;
    } else if (widget.controlledValue == null &&
        widget.initialValue != oldWidget.initialValue &&
        widget.initialValue != _ctrl.text) {
      _ctrl.text = widget.initialValue;
    }
  }

  @override
  void dispose() {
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
          obscureText: widget.obscureText,
          maxLines: widget.obscureText ? 1 : widget.maxLines,
          minLines: widget.obscureText ? 1 : widget.minLines,
          keyboardType: widget.maxLines > 1 ? TextInputType.multiline : TextInputType.text,
          textInputAction: widget.maxLines > 1 ? TextInputAction.newline : TextInputAction.go,
          onChanged: widget.field.isEmpty ? null : (v) => widget.onFormChanged?.call(widget.field, v),
          onSubmitted: widget.onSubmitted,
          decoration: InputDecoration(
            hintText: widget.placeholder.isEmpty ? null : widget.placeholder,
            isDense: true,
            filled: true,
            fillColor: theme.colorScheme.surfaceContainerHighest.withOpacity(0.45),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: theme.dividerColor.withOpacity(0.4)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: theme.dividerColor.withOpacity(0.4)),
            ),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
        ),
      ],
    );
  }
}
