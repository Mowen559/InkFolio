import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// 推导与当前宿主明暗匹配的独立 [ShadThemeData]，确保任意 Material 页面均可直接挂载 shadcn_ui 控件。
ShadThemeData resolveHostShadTheme(BuildContext context) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return ShadThemeData(
    brightness: isDark ? Brightness.dark : Brightness.light,
    colorScheme: isDark ? const ShadZincColorScheme.dark() : const ShadZincColorScheme.light(),
  );
}

/// 基于 `shadcn_ui` 的 DSL `DatePicker`（日期选择器，回传 ISO `YYYY-MM-DD`）。
class DslKitDatePicker extends StatefulWidget {
  final String placeholder;
  final DateTime? initialDate;
  final ValueChanged<String> onChanged;

  const DslKitDatePicker({
    super.key,
    this.placeholder = '选择日期',
    this.initialDate,
    required this.onChanged,
  });

  @override
  State<DslKitDatePicker> createState() => _DslKitDatePickerState();
}

class _DslKitDatePickerState extends State<DslKitDatePicker> {
  DateTime? _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialDate;
  }

  String _formatIso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final shadTheme = resolveHostShadTheme(context);
    return ShadTheme(
      data: shadTheme,
      child: ShadDatePicker(
        selected: _selected,
        placeholder: Text(widget.placeholder),
        formatDate: _formatIso,
        onChanged: (next) {
          setState(() => _selected = next);
          if (next != null) widget.onChanged(_formatIso(next));
        },
      ),
    );
  }
}

/// 基于 `shadcn_ui` 的 DSL `Tooltip`（悬浮 / 长按文字提示气泡）。
class DslKitTooltip extends StatelessWidget {
  final String message;
  final Widget child;

  const DslKitTooltip({super.key, required this.message, required this.child});

  @override
  Widget build(BuildContext context) {
    return ShadTheme(
      data: resolveHostShadTheme(context),
      child: ShadTooltip(
        builder: (_) => Text(message, style: const TextStyle(fontSize: 12)),
        child: child,
      ),
    );
  }
}

/// 基于 `shadcn_ui` 的 DSL `Popover`（点击弹出浮层容器）。
class DslKitPopover extends StatefulWidget {
  final String triggerLabel;
  final String title;
  final Widget content;

  const DslKitPopover({
    super.key,
    this.triggerLabel = '打开浮层',
    this.title = '',
    required this.content,
  });

  @override
  State<DslKitPopover> createState() => _DslKitPopoverState();
}

class _DslKitPopoverState extends State<DslKitPopover> {
  final _ctrl = ShadPopoverController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shadTheme = resolveHostShadTheme(context);
    return ShadTheme(
      data: shadTheme,
      child: ShadPopover(
        controller: _ctrl,
        popover: (_) => ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.title.isNotEmpty) ...[
                Text(widget.title, style: shadTheme.textTheme.small.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
              ],
              widget.content,
            ],
          ),
        ),
        child: ShadButton.outline(
          onPressed: _ctrl.toggle,
          child: Text(widget.triggerLabel),
        ),
      ),
    );
  }
}

/// 基于 `shadcn_ui` 的 DSL `Dialog`（模态对话框触发器）。
class DslKitDialogTrigger extends StatelessWidget {
  final String triggerLabel;
  final String title;
  final String description;
  final Widget? content;

  const DslKitDialogTrigger({
    super.key,
    this.triggerLabel = '打开对话框',
    required this.title,
    this.description = '',
    this.content,
  });

  @override
  Widget build(BuildContext context) {
    final shadTheme = resolveHostShadTheme(context);
    return ShadTheme(
      data: shadTheme,
      child: Builder(
        builder: (shadCtx) => ShadButton.outline(
          onPressed: () {
            showShadDialog<void>(
              context: shadCtx,
              builder: (dlgCtx) => ShadTheme(
                data: shadTheme,
                child: ShadDialog(
                  title: Text(title),
                  description: description.isNotEmpty ? Text(description) : null,
                  actions: [
                    ShadButton(
                      onPressed: () => Navigator.of(dlgCtx).pop(),
                      child: const Text('确定'),
                    ),
                  ],
                  child: content,
                ),
              ),
            );
          },
          child: Text(triggerLabel),
        ),
      ),
    );
  }
}
