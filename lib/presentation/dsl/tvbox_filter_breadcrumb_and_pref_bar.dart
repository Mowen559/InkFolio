import 'package:flutter/material.dart';
import '../../core/toolkits/tvbox_style_helper.dart';
import '../theme/deep_ui_tokens.dart';
import 'dsl_facet_filter_sheet.dart';

/// 自适应筛选条 + 按需 `folder` 目录面包屑（`PopScope` 优先退栈）+ 本机布局偏好弹层。
class TvboxFilterBreadcrumbAndPrefBar extends StatefulWidget {
  final List<Map<String, dynamic>> filterGroups;
  final Map<String, List<String>> selectedFilters;
  final ValueChanged<Map<String, List<String>>> onApplyFilters;
  final List<TvboxFolderFrame> folderStack;
  final ValueChanged<int> onPopToDepth;
  final TvboxStylePref pref;
  final ValueChanged<TvboxStylePref> onPrefChanged;
  final VoidCallback onResetPref;

  const TvboxFilterBreadcrumbAndPrefBar({
    super.key,
    this.filterGroups = const [],
    this.selectedFilters = const {},
    required this.onApplyFilters,
    this.folderStack = const [],
    required this.onPopToDepth,
    required this.pref,
    required this.onPrefChanged,
    required this.onResetPref,
  });

  @override
  State<TvboxFilterBreadcrumbAndPrefBar> createState() => _TvboxFilterBreadcrumbAndPrefBarState();
}

class _TvboxFilterBreadcrumbAndPrefBarState extends State<TvboxFilterBreadcrumbAndPrefBar> {
  bool _expanded = false;

  void _openPrefSheet(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: tokens.surfaceElevated,
      builder: (ctx) {
        var draft = widget.pref;
        return StatefulBuilder(builder: (_, setModalState) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('本机布局偏好', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: tokens.textPrimary)),
                    const Spacer(),
                    TextButton(
                      onPressed: () {
                        widget.onResetPref();
                        Navigator.of(ctx).pop();
                      },
                      child: const Text('恢复跟随源默认'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final m in const [
                      (TvboxPrefMode.auto, '跟随源默认'),
                      (TvboxPrefMode.posterV, '竖版海报'),
                      (TvboxPrefMode.posterH, '横版海报'),
                      (TvboxPrefMode.list, '列表'),
                      (TvboxPrefMode.text, '纯文本'),
                    ])
                      ChoiceChip(
                        selected: draft.mode == m.$1,
                        label: Text(m.$2),
                        onSelected: (_) {
                          draft = draft.copyWith(mode: m.$1);
                          setModalState(() {});
                          widget.onPrefChanged(draft);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final d in const [
                      (TvboxDensity.compact, '紧凑'),
                      (TvboxDensity.normal, '标准'),
                      (TvboxDensity.relaxed, '宽松'),
                    ])
                      ChoiceChip(
                        selected: draft.density == d.$1,
                        label: Text(d.$2),
                        onSelected: (_) {
                          draft = draft.copyWith(density: d.$1);
                          setModalState(() {});
                          widget.onPrefChanged(draft);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('显示角标', style: TextStyle(fontSize: 13)),
                        value: draft.showBadge,
                        onChanged: (v) {
                          draft = draft.copyWith(showBadge: v == true);
                          setModalState(() {});
                          widget.onPrefChanged(draft);
                        },
                      ),
                    ),
                    Expanded(
                      child: CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('显示副标', style: TextStyle(fontSize: 13)),
                        value: draft.showSubtitle,
                        onChanged: (v) {
                          draft = draft.copyWith(showSubtitle: v == true);
                          setModalState(() {});
                          widget.onPrefChanged(draft);
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    return PopScope(
      canPop: widget.folderStack.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.folderStack.isNotEmpty) {
          widget.onPopToDepth(widget.folderStack.length - 1);
        }
      },
      child: LayoutBuilder(builder: (context, box) {
        final isWide = box.maxWidth >= 768;
        final visibleGroups = _expanded ? widget.filterGroups : widget.filterGroups.take(2).toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.folderStack.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  children: [
                    InkWell(
                      onTap: () => widget.onPopToDepth(0),
                      child: Text('根目录', style: TextStyle(fontSize: 12.5, color: tokens.textMuted)),
                    ),
                    for (var i = 0; i < widget.folderStack.length; i++) ...[
                      Icon(Icons.chevron_right_rounded, size: 15, color: tokens.textMuted),
                      InkWell(
                        onTap: i == widget.folderStack.length - 1 ? null : () => widget.onPopToDepth(i + 1),
                        child: Text(
                          widget.folderStack[i].title,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: i == widget.folderStack.length - 1 ? FontWeight.w600 : FontWeight.w400,
                            color: i == widget.folderStack.length - 1 ? tokens.textPrimary : tokens.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            Row(
              children: [
                if (!isWide && widget.filterGroups.isNotEmpty)
                  DslFacetFilterSheet(
                    groups: widget.filterGroups,
                    props: {'title': '筛选', 'selected': widget.selectedFilters},
                    onApply: widget.onApplyFilters,
                  )
                else if (isWide && widget.filterGroups.length > 2)
                  TextButton.icon(
                    onPressed: () => setState(() => _expanded = !_expanded),
                    icon: Icon(_expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 17),
                    label: Text(_expanded ? '收起筛选' : '展开更多筛选'),
                  ),
                const Spacer(),
                OutlinedButton.icon(
                  onPressed: () => _openPrefSheet(context),
                  icon: const Icon(Icons.view_quilt_outlined, size: 16),
                  label: const Text('布局偏好', style: TextStyle(fontSize: 12.5)),
                  style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
                ),
              ],
            ),
            if (isWide && visibleGroups.isNotEmpty) ...[
              const SizedBox(height: 6),
              for (final group in visibleGroups)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        Text('${group['title'] ?? group['name'] ?? ''}', style: TextStyle(fontSize: 12, color: tokens.textMuted)),
                        const SizedBox(width: 8),
                        for (final opt in ((group['options'] as List?) ?? const []).whereType<Map>())
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Builder(builder: (_) {
                              final gId = '${group['id'] ?? ''}';
                              final oId = '${opt['id'] ?? opt['value'] ?? ''}';
                              final active = (widget.selectedFilters[gId] ?? const []).contains(oId);
                              return ChoiceChip(
                                selected: active,
                                label: Text('${opt['label'] ?? opt['n'] ?? oId}', style: const TextStyle(fontSize: 12)),
                                onSelected: (_) {
                                  final next = Map<String, List<String>>.from(widget.selectedFilters);
                                  next[gId] = active ? [] : [oId];
                                  widget.onApplyFilters(next);
                                },
                              );
                            }),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        );
      }),
    );
  }
}
