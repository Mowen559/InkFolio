import 'package:flutter/material.dart';
import 'dsl_media_experience_helpers.dart';

class DslFacetFilterSheet extends StatelessWidget {
  final List<Map<String, dynamic>> groups;
  final Map<String, dynamic> props;
  final ValueChanged<Map<String, List<String>>> onApply;

  const DslFacetFilterSheet(
      {super.key,
      required this.groups,
      required this.props,
      required this.onApply});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selectedCount = _selection(props['selected'])
        .values
        .fold<int>(0, (sum, values) => sum + values.length);
    return OutlinedButton.icon(
      onPressed: () => _open(context),
      icon: const Icon(Icons.tune_rounded, size: 18),
      label: Text(
          '${props['title'] ?? '筛选'}${selectedCount > 0 ? ' · $selectedCount' : ''}'),
      style: OutlinedButton.styleFrom(
          shape: const StadiumBorder(),
          foregroundColor: theme.colorScheme.onSurface),
    );
  }

  Future<void> _open(BuildContext context) async {
    final result = await showModalBottomSheet<Map<String, List<String>>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) => _FacetDraftSheet(
          groups: groups, initial: _selection(props['selected']), props: props),
    );
    if (result != null) onApply(result);
  }

  Map<String, List<String>> _selection(dynamic raw) {
    if (raw is! Map) return {};
    return raw.map((key, value) => MapEntry(
        '$key', value is List ? value.map((v) => '$v').toList() : <String>[]));
  }
}

class _FacetDraftSheet extends StatefulWidget {
  final List<Map<String, dynamic>> groups;
  final Map<String, List<String>> initial;
  final Map<String, dynamic> props;

  const _FacetDraftSheet(
      {required this.groups, required this.initial, required this.props});

  @override
  State<_FacetDraftSheet> createState() => _FacetDraftSheetState();
}

class _FacetDraftSheetState extends State<_FacetDraftSheet> {
  late Map<String, List<String>> _draft;

  @override
  void initState() {
    super.initState();
    _draft = widget.initial.map((key, values) => MapEntry(key, [...values]));
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              20, 4, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${widget.props['title'] ?? '筛选'}',
                  style: Theme.of(context)
                      .textTheme
                      .titleLarge
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 18),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final group in widget.groups) _buildGroup(group)
                      ]),
                ),
              ),
              const SizedBox(height: 14),
              Row(children: [
                TextButton(
                    onPressed: () => setState(() => _draft =
                        mediaFacetDefaultSelections(
                            widget.groups, widget.props['defaults'])),
                    child: Text('${widget.props['resetLabel'] ?? '重置'}')),
                const Spacer(),
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text('${widget.props['cancelLabel'] ?? '取消'}')),
                const SizedBox(width: 8),
                FilledButton(
                    onPressed: () => Navigator.pop(context, _draft),
                    child: Text('${widget.props['applyLabel'] ?? '应用'}')),
              ]),
            ],
          ),
        ),
      );

  Widget _buildGroup(Map<String, dynamic> group) {
    final id = '${group['id'] ?? ''}';
    final options = group['options'] is List
        ? (group['options'] as List).whereType<Map>().toList()
        : const <Map>[];
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${group['title'] ?? group['label'] ?? id}',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 7, children: [
          for (final option in options)
            _optionChip(id, '${option['id'] ?? option['value'] ?? ''}',
                '${option['label'] ?? option['title'] ?? ''}'),
        ]),
      ]),
    );
  }

  Widget _optionChip(String groupId, String optionId, String label) {
    final selected = (_draft[groupId] ?? const []).contains(optionId);
    return FilterChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => setState(() {
        final values = [...?_draft[groupId]];
        selected ? values.remove(optionId) : values.add(optionId);
        _draft[groupId] = values;
      }),
    );
  }
}
