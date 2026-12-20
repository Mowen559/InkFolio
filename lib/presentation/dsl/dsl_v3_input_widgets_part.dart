part of 'dsl_v3_widgets.dart';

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
    if (oldWidget.value != widget.value)
      _draft = widget.value.clamp(widget.min, widget.max);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(widget.label, style: const TextStyle(fontSize: 12)),
          if (widget.showValue)
            Text(_draft.round().toString(),
                style: TextStyle(
                    fontSize: 12, color: Theme.of(context).hintColor)),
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

  const DslV3KeyValueWidget(
      {super.key, required this.items, required this.stacked});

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
              decoration: i > 0
                  ? BoxDecoration(
                      border: Border(
                          top: BorderSide(
                              color: theme.dividerColor.withOpacity(0.35))))
                  : null,
              child: stacked
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                          Text('${items[i]['label'] ?? ''}',
                              style: TextStyle(
                                  fontSize: 11.5, color: theme.hintColor)),
                          const SizedBox(height: 2),
                          Text('${items[i]['value'] ?? ''}',
                              style: const TextStyle(
                                  fontSize: 12.5, fontWeight: FontWeight.w600)),
                        ])
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                          Text('${items[i]['label'] ?? ''}',
                              style: TextStyle(
                                  fontSize: 12, color: theme.hintColor)),
                          const SizedBox(width: 12),
                          Flexible(
                            child:
                                Row(mainAxisSize: MainAxisSize.min, children: [
                              Flexible(
                                  child: Text('${items[i]['value'] ?? ''}',
                                      style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600),
                                      overflow: TextOverflow.ellipsis)),
                              if (items[i]['copyable'] == true) ...[
                                const SizedBox(width: 6),
                                InkWell(
                                  onTap: () => Clipboard.setData(ClipboardData(
                                      text: '${items[i]['value'] ?? ''}')),
                                  child: Icon(Icons.copy_rounded,
                                      size: 14, color: theme.hintColor),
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
      child: Text(text,
          style: const TextStyle(fontSize: 11.5, color: Colors.amber)),
    );
  }
}
