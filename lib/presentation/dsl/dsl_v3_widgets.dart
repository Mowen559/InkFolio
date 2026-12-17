import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../components/tv_focusable_card.dart';

Widget buildDslSectionHeaderWidget(
  BuildContext context,
  Map<String, dynamic> props, {
  String variant = 'default',
  Widget? trailingWidget,
  VoidCallback? onTrailingTap,
}) {
  final theme = Theme.of(context);
  final isDark = theme.brightness == Brightness.dark;
  final title = props['title']?.toString() ?? '';
  final subtitle = props['subtitle']?.toString() ?? '';
  final trailingText = props['trailingText']?.toString() ?? '';
  if (title.isEmpty && trailingWidget == null && trailingText.isEmpty) return const SizedBox.shrink();
  final isCategoryMoreRow = variant == 'category-more-row';
  return Padding(
    padding: EdgeInsets.only(top: isCategoryMoreRow ? 14 : 10, bottom: isCategoryMoreRow ? 12 : 14),
    child: Row(
      crossAxisAlignment: isCategoryMoreRow ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (title.isNotEmpty)
                Text(title, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: theme.colorScheme.onSurface, letterSpacing: 0.2)),
              if (subtitle.isNotEmpty) ...[
                if (title.isNotEmpty) const SizedBox(height: 4),
                Text(subtitle, maxLines: 4, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
              ],
            ],
          ),
        ),
        if (trailingWidget != null) ...[
          const SizedBox(width: 10),
          trailingWidget,
        ] else if (trailingText.isNotEmpty && isCategoryMoreRow) ...[
          const SizedBox(width: 10),
          TvFocusable(
            scaleMultiplier: 1.04,
            borderRadius: BorderRadius.circular(999),
            onTap: onTrailingTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
              decoration: BoxDecoration(
                color: isDark ? Colors.white.withOpacity(0.10) : Colors.black.withOpacity(0.05),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: isDark ? Colors.white.withOpacity(0.12) : Colors.black.withOpacity(0.07),
                  width: 0.8,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    trailingText.replaceAll('>', '').trim(),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface.withOpacity(0.82)),
                  ),
                  const SizedBox(width: 2),
                  Icon(Icons.chevron_right_rounded, size: 15, color: theme.colorScheme.onSurface.withOpacity(0.72)),
                ],
              ),
            ),
          ),
        ] else if (trailingText.isNotEmpty) ...[
          const SizedBox(width: 10),
          TvFocusable(
            scaleMultiplier: 1.04,
            borderRadius: BorderRadius.circular(8),
            onTap: onTrailingTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Text(trailingText, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: theme.hintColor)),
            ),
          ),
        ],
      ],
    ),
  );
}

class DslV3NavBar extends StatelessWidget {
  final List<Map<String, dynamic>> items;
  final String activeKey;
  final bool isBottom;
  final void Function(String key, String label) onSelect;
  final Widget? body;
  final bool expandBody;

  const DslV3NavBar({
    super.key,
    required this.items,
    required this.activeKey,
    required this.isBottom,
    required this.onSelect,
    this.body,
    this.expandBody = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bar = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final it in items) ...[
            Builder(builder: (_) {
              final key = '${it['key'] ?? ''}';
              final label = '${it['label'] ?? key}';
              final active = key == activeKey;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(label),
                  selected: active,
                  onSelected: (_) => onSelect(key, label),
                ),
              );
            }),
          ],
        ],
      ),
    );
    final styledBar = isBottom
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: theme.dividerColor.withOpacity(0.5)),
            ),
            child: bar,
          )
        : Container(
            padding: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: theme.dividerColor.withOpacity(0.4)))),
            child: bar,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: expandBody ? MainAxisSize.max : MainAxisSize.min,
      children: [
        if (!isBottom) styledBar,
        if (!isBottom && body != null) const SizedBox(height: 12),
        if (body != null) (expandBody ? Expanded(child: body!) : body!),
        if (isBottom && body != null) const SizedBox(height: 12),
        if (isBottom) styledBar,
      ],
    );
  }
}

class DslV3ProgressWidget extends StatelessWidget {
  final double value;
  final double max;
  final bool ring;
  final String label;

  const DslV3ProgressWidget({super.key, required this.value, required this.max, required this.ring, required this.label});

  @override
  Widget build(BuildContext context) {
    final ratio = max > 0 ? (value / max).clamp(0.0, 1.0) : 0.0;
    final pct = (ratio * 100).round();
    if (ring) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(width: 40, height: 40, child: CircularProgressIndicator(value: ratio, strokeWidth: 4)),
          const SizedBox(width: 10),
          Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (label.isNotEmpty) Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            Text('$pct%', style: TextStyle(fontSize: 11.5, color: Theme.of(context).hintColor)),
          ]),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(label.isNotEmpty ? label : '进度', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
          Text('$pct%', style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
        ]),
        const SizedBox(height: 6),
        ClipRRect(borderRadius: BorderRadius.circular(999), child: LinearProgressIndicator(value: ratio, minHeight: 7)),
      ],
    );
  }
}

class DslV3SliderWidget extends StatefulWidget {
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String label;
  final bool showValue;
  final void Function(double val)? onChange;
  final void Function(double val)? onChangeEnd;

  const DslV3SliderWidget({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    this.divisions,
    required this.label,
    required this.showValue,
    this.onChange,
    this.onChangeEnd,
  });

  @override
  State<DslV3SliderWidget> createState() => _DslV3SliderWidgetState();
}

class _DslV3SliderWidgetState extends State<DslV3SliderWidget> {
  late double _draft = widget.value.clamp(widget.min, widget.max);

  @override
  void didUpdateWidget(covariant DslV3SliderWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) _draft = widget.value.clamp(widget.min, widget.max);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(widget.label, style: const TextStyle(fontSize: 12)),
          if (widget.showValue) Text(_draft.round().toString(), style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
        ]),
        Slider(
          value: _draft,
          min: widget.min,
          max: widget.max > widget.min ? widget.max : widget.min + 1,
          divisions: widget.divisions,
          onChanged: (v) {
            setState(() => _draft = v);
            widget.onChange?.call(v);
          },
          onChangeEnd: widget.onChangeEnd,
        ),
      ],
    );
  }
}

class DslV3ChipGroupWidget extends StatelessWidget {
  final List<Map<String, dynamic>> options;
  final dynamic value;
  final bool multiple;
  final void Function(dynamic nextValue, String label) onSelect;

  const DslV3ChipGroupWidget({
    super.key,
    required this.options,
    required this.value,
    required this.multiple,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final selected = value is List
        ? (value as List).map((e) => '$e').toSet()
        : (value != null ? {'$value'} : <String>{});
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        for (final opt in options)
          Builder(builder: (_) {
            final val = '${opt['value'] ?? opt['label'] ?? ''}';
            final label = '${opt['label'] ?? val}';
            final active = selected.contains(val);
            return FilterChip(
              label: Text(label, style: const TextStyle(fontSize: 12)),
              selected: active,
              onSelected: (_) {
                if (multiple) {
                  final next = Set<String>.from(selected);
                  if (next.contains(val)) {
                    next.remove(val);
                  } else {
                    next.add(val);
                  }
                  onSelect(next.toList(), label);
                } else {
                  onSelect(val, label);
                }
              },
            );
          }),
      ],
    );
  }
}

class DslV3KeyValueWidget extends StatelessWidget {
  final List<Map<String, dynamic>> items;
  final bool stacked;

  const DslV3KeyValueWidget({super.key, required this.items, required this.stacked});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withOpacity(0.5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < items.length; i++)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: i > 0 ? BoxDecoration(border: Border(top: BorderSide(color: theme.dividerColor.withOpacity(0.35)))) : null,
              child: stacked
                  ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${items[i]['label'] ?? ''}', style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                      const SizedBox(height: 2),
                      Text('${items[i]['value'] ?? ''}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                    ])
                  : Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                      Text('${items[i]['label'] ?? ''}', style: TextStyle(fontSize: 12, color: theme.hintColor)),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Flexible(child: Text('${items[i]['value'] ?? ''}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis)),
                          if (items[i]['copyable'] == true) ...[
                            const SizedBox(width: 6),
                            InkWell(
                              onTap: () => Clipboard.setData(ClipboardData(text: '${items[i]['value'] ?? ''}')),
                              child: Icon(Icons.copy_rounded, size: 14, color: theme.hintColor),
                            ),
                          ],
                        ]),
                      ),
                    ]),
            ),
        ],
      ),
    );
  }
}

class DslV3TruncationBanner extends StatelessWidget {
  final String text;
  const DslV3TruncationBanner({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.amber.withOpacity(0.14),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.amber.withOpacity(0.4)),
      ),
      child: Text(text, style: const TextStyle(fontSize: 11.5, color: Colors.amber)),
    );
  }
}
