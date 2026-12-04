import 'package:flutter/material.dart';
import '../../core/device/device_profile.dart';
import '../../core/router/action_models.dart';
import 'hiker_rich_text.dart';
import 'tv_focusable_card.dart';

/// 海阔规则通用选择弹窗 (支持手机悬浮底栏与平板/桌面/TV 居中弹窗自适应)
class HikerSelectDialog extends StatefulWidget {
  final String title;
  final List<String> options;
  final bool isBottomSheet;
  final int? initialSelectedIndex;
  final String? extraButtonTitle;

  const HikerSelectDialog({
    super.key,
    required this.title,
    required this.options,
    this.isBottomSheet = false,
    this.initialSelectedIndex,
    this.extraButtonTitle,
  });

  /// 根据设备形态自适应弹出居中对话框或悬浮底部卡片
  static Future<HikerSelectResult?> show(
    BuildContext context, {
    required String title,
    required List<String> options,
    int? initialSelectedIndex,
    String? extraButtonTitle,
  }) async {
    final isCompact = DeviceProfile.isCompact(context);
    if (isCompact) {
      return showModalBottomSheet<HikerSelectResult>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black54,
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              12,
              0,
              12,
              12 + MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: HikerSelectDialog(
              title: title,
              options: options,
              isBottomSheet: true,
              initialSelectedIndex: initialSelectedIndex,
              extraButtonTitle: extraButtonTitle,
            ),
          ),
        ),
      );
    }

    return showDialog<HikerSelectResult>(
      context: context,
      barrierColor: Colors.black54,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: HikerSelectDialog(
            title: title,
            options: options,
            isBottomSheet: false,
            initialSelectedIndex: initialSelectedIndex,
            extraButtonTitle: extraButtonTitle,
          ),
        ),
      ),
    );
  }

  @override
  State<HikerSelectDialog> createState() => _HikerSelectDialogState();
}

class _HikerSelectDialogState extends State<HikerSelectDialog> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  String _keyword = '';

  @override
  void initState() {
    super.initState();
    final sel = widget.initialSelectedIndex;
    if (sel != null && sel > 3 && sel < widget.options.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scrollController.hasClients) {
          final targetOffset = ((sel - 2) * 54.0).clamp(
            0.0,
            _scrollController.position.maxScrollExtent,
          );
          _scrollController.jumpTo(targetOffset);
        }
      });
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final screenHeight = MediaQuery.of(context).size.height;
    final showSearch = widget.options.length >= 8;

    final filtered = <_IndexedOption>[];
    final kw = _keyword.trim().toLowerCase();
    for (var i = 0; i < widget.options.length; i++) {
      final raw = widget.options[i];
      if (kw.isEmpty) {
        filtered.add(_IndexedOption(raw: raw, originalIndex: i));
      } else {
        final plain = HikerRichText.getPlainText(raw).toLowerCase();
        if (plain.contains(kw)) {
          filtered.add(_IndexedOption(raw: raw, originalIndex: i));
        }
      }
    }

    return Container(
      constraints: BoxConstraints(
        maxHeight: screenHeight * (widget.isBottomSheet ? 0.72 : 0.75),
      ),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: colorScheme.outlineVariant.withOpacity(0.45),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.18),
            blurRadius: 32,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.isBottomSheet)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: colorScheme.onSurfaceVariant.withOpacity(0.28),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),

          // 顶部标题栏
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              widget.isBottomSheet ? 12 : 18,
              14,
              14,
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer.withOpacity(0.75),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    Icons.tune_rounded,
                    size: 18,
                    color: colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          fontSize: 16.5,
                          letterSpacing: -0.2,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '共 ${widget.options.length} 项可选',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant.withOpacity(0.75),
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.extraButtonTitle != null &&
                    widget.extraButtonTitle!.trim().isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: TvFocusable(
                      borderRadius: BorderRadius.circular(20),
                      scaleMultiplier: 1.05,
                      onTap: () => Navigator.of(context).pop(
                        HikerSelectResult(
                          value: '',
                          index: -2,
                          title: widget.extraButtonTitle!.trim(),
                        ),
                      ),
                      child: ExcludeFocus(
                        child: FilledButton.tonalIcon(
                          onPressed: () => Navigator.of(context).pop(
                            HikerSelectResult(
                              value: '',
                              index: -2,
                              title: widget.extraButtonTitle!.trim(),
                            ),
                          ),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            minimumSize: const Size(0, 34),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            textStyle: const TextStyle(
                                fontSize: 12.5, fontWeight: FontWeight.w600),
                          ),
                          icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                          label: Text(widget.extraButtonTitle!.trim()),
                        ),
                      ),
                    ),
                  ),
                ],
                TvFocusable(
                  borderRadius: BorderRadius.circular(18),
                  scaleMultiplier: 1.08,
                  onTap: () => Navigator.of(context).pop(null),
                  child: ExcludeFocus(
                    child: IconButton(
                      onPressed: () => Navigator.of(context).pop(null),
                      tooltip: '关闭',
                      style: IconButton.styleFrom(
                        backgroundColor:
                            colorScheme.surfaceContainerHighest.withOpacity(0.55),
                        foregroundColor: colorScheme.onSurfaceVariant,
                        minimumSize: const Size(34, 34),
                        padding: EdgeInsets.zero,
                      ),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 选项较多时自动展示搜索框
          if (showSearch)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: TextField(
                controller: _searchController,
                onChanged: (val) => setState(() => _keyword = val),
                style: const TextStyle(fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: '搜索选项...',
                  hintStyle: TextStyle(
                    fontSize: 13,
                    color: colorScheme.onSurfaceVariant.withOpacity(0.65),
                  ),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: colorScheme.onSurfaceVariant.withOpacity(0.7),
                  ),
                  suffixIcon: _keyword.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.cancel_rounded, size: 16),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _keyword = '');
                          },
                        )
                      : null,
                  isDense: true,
                  filled: true,
                  fillColor:
                      colorScheme.surfaceContainerHighest.withOpacity(0.45),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),

          Divider(
            height: 1,
            thickness: 1,
            color: colorScheme.outlineVariant.withOpacity(0.3),
          ),

          // 选项列表区域 (紧凑自适应高度)
          Flexible(
            child: filtered.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 36),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.inbox_rounded,
                          size: 32,
                          color: colorScheme.onSurfaceVariant.withOpacity(0.4),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '没有匹配的选项',
                          style: TextStyle(
                            fontSize: 13,
                            color: colorScheme.onSurfaceVariant.withOpacity(0.7),
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    controller: _scrollController,
                    shrinkWrap: filtered.length <= 20,
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (_, idx) {
                      final item = filtered[idx];
                      final isSelected =
                          (widget.initialSelectedIndex != null &&
                              item.originalIndex == widget.initialSelectedIndex) ||
                          HikerRichText.isHighlighted(item.raw);
                      final selectedIdx = filtered.indexWhere((opt) =>
                          (widget.initialSelectedIndex != null &&
                              opt.originalIndex == widget.initialSelectedIndex) ||
                          HikerRichText.isHighlighted(opt.raw));
                      final focusTargetIdx = selectedIdx >= 0 ? selectedIdx : 0;

                      return TvFocusable(
                        autoFocus: idx == focusTargetIdx,
                        borderRadius: BorderRadius.circular(14),
                        scaleMultiplier: 1.02,
                        onTap: () => Navigator.of(context).pop(
                          HikerSelectResult(
                            value: item.raw,
                            index: item.originalIndex,
                          ),
                        ),
                        builder: (_, isFocused) => Container(
                          decoration: BoxDecoration(
                            color: isFocused
                                ? colorScheme.primary.withOpacity(0.14)
                                : (isSelected
                                    ? colorScheme.primary.withOpacity(0.10)
                                    : colorScheme.surfaceContainerHighest
                                        .withOpacity(0.32)),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isSelected
                                  ? colorScheme.primary.withOpacity(0.42)
                                  : colorScheme.outlineVariant.withOpacity(0.22),
                              width: 1,
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: HikerRichText(
                                    text: item.raw,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      height: 1.35,
                                      fontWeight: isSelected
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                      color: isSelected
                                          ? colorScheme.primary
                                          : colorScheme.onSurface,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                if (isSelected)
                                  Icon(
                                    Icons.check_circle_rounded,
                                    color: colorScheme.primary,
                                    size: 19,
                                  )
                                else
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    color: colorScheme.onSurfaceVariant
                                        .withOpacity(0.38),
                                    size: 18,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _IndexedOption {
  final String raw;
  final int originalIndex;

  const _IndexedOption({
    required this.raw,
    required this.originalIndex,
  });
}
