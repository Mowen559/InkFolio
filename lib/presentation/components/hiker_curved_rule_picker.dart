import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/device_profile.dart';
import '../../core/guide/feature_guide_anchor_registry.dart';
import '../../domain/models/rule.dart';
import 'hiker_rule_avatar.dart';
import 'sidebar_rule_actions_menu.dart';
import 'tv_focusable_card.dart';

/// Shared cylindrical picker used by touch, desktop, and TV layouts.
class HikerCurvedRulePicker extends StatefulWidget {
  final List<HikerRule> rules;
  final String Function(HikerRule) groupName;
  final HikerRule? currentRule;
  final HikerRule? inspectedRule;
  final ValueChanged<HikerRule>? onInspect;
  final ValueChanged<HikerRule> onActivate;
  final ValueChanged<HikerRule>? onMoreAction;
  final bool isBatchMode;
  final Set<String> selectedRuleIds;
  final ValueChanged<HikerRule>? onToggleSelect;
  final bool autofocus;
  final bool showHeader;
  final FocusNode? focusNode;

  const HikerCurvedRulePicker({
    super.key,
    required this.rules,
    required this.groupName,
    required this.currentRule,
    this.inspectedRule,
    this.onInspect,
    required this.onActivate,
    this.onMoreAction,
    this.isBatchMode = false,
    this.selectedRuleIds = const {},
    this.onToggleSelect,
    this.autofocus = false,
    this.showHeader = true,
    this.focusNode,
  });

  @override
  State<HikerCurvedRulePicker> createState() => _HikerCurvedRulePickerState();
}

class _HikerCurvedRulePickerState extends State<HikerCurvedRulePicker> {
  late final FixedExtentScrollController _scroll;
  final FocusNode _ownedFocus = FocusNode(debugLabel: 'curved-rule-picker');
  FocusNode get _focus => widget.focusNode ?? _ownedFocus;
  int _center = 0;

  Map<String, List<HikerRule>> get _groups {
    final groups = <String, List<HikerRule>>{};
    for (final rule in widget.rules) {
      groups.putIfAbsent(widget.groupName(rule), () => []).add(rule);
    }
    return groups;
  }

  int _activeIndex() {
    final index =
        widget.rules.indexWhere((rule) => rule.id == widget.currentRule?.id);
    return index < 0 ? 0 : index;
  }

  @override
  void initState() {
    super.initState();
    _center = _activeIndex();
    _scroll = FixedExtentScrollController(initialItem: _center);
  }

  @override
  void didUpdateWidget(covariant HikerCurvedRulePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldIds = oldWidget.rules.map((rule) => rule.id).join('|');
    final newIds = widget.rules.map((rule) => rule.id).join('|');
    if (oldIds != newIds ||
        oldWidget.currentRule?.id != widget.currentRule?.id) {
      final active = _activeIndex();
      _center = active;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients && widget.rules.isNotEmpty) {
          _scroll.jumpToItem(active);
        }
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    if (widget.focusNode == null) _ownedFocus.dispose();
    super.dispose();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp && _center > 0) {
      _scroll.animateToItem(_center - 1,
          duration: const Duration(milliseconds: 190),
          curve: Curves.easeOutCubic);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown &&
        _center < widget.rules.length - 1) {
      _scroll.animateToItem(_center + 1,
          duration: const Duration(milliseconds: 190),
          curve: Curves.easeOutCubic);
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.select ||
            key == LogicalKeyboardKey.space)) {
      _activateCenter();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _activateCenter() {
    if (widget.rules.isNotEmpty && _center < widget.rules.length) {
      widget.onActivate(widget.rules[_center]);
    }
  }

  void _centerItem(int index) {
    setState(() => _center = index);
  }

  void _handleCardTap(HikerRule rule) {
    if (widget.isBatchMode) { widget.onToggleSelect?.call(rule); return; }
    if (widget.onInspect == null) { widget.onActivate(rule); return; }
    if (widget.inspectedRule?.id == rule.id) { widget.onActivate(rule); } else { widget.onInspect!(rule); }
  }

  bool _startsGroup(int index) =>
      index == 0 ||
      widget.groupName(widget.rules[index - 1]) !=
          widget.groupName(widget.rules[index]);

  Widget _item(BuildContext context, int index) {
    final rule = widget.rules[index];
    final isCenter = index == _center;
    final isRunning = rule.id == widget.currentRule?.id;
    final isSel = widget.isBatchMode && widget.selectedRuleIds.contains(rule.id);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isTv = DeviceProfile.isTv(context);
    final compact = MediaQuery.sizeOf(context).width < 380;
    return Column(children: [
      SizedBox(
        height: 14,
        child: _startsGroup(index)
            ? Align(
                alignment: Alignment.centerLeft,
                child: Text(widget.groupName(rule),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: isTv ? 13 : 10,
                        color: theme.hintColor.withOpacity(0.86),
                        fontWeight: FontWeight.w600)))
            : null,
      ),
      Expanded(
          child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (isCenter) {
            _handleCardTap(rule);
          } else {
            widget.onInspect?.call(rule);
            _scroll.animateToItem(index,
                duration: const Duration(milliseconds: 230),
                curve: Curves.easeOutCubic);
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          margin: EdgeInsets.symmetric(
              horizontal: compact ? (isCenter ? 12 : 18) : (isCenter ? 22 : 34),
              vertical: 5),
          padding: EdgeInsets.symmetric(
              horizontal: compact ? 9 : 14, vertical: isCenter ? 10 : 8),
          decoration: BoxDecoration(
            color: isCenter
                ? colors.primaryContainer.withOpacity(isTv ? 0.84 : 0.62)
                : colors.surface.withOpacity(isTv ? 0.94 : 0.48),
            borderRadius: BorderRadius.circular(17),
            border: Border.all(
              color: isCenter
                  ? colors.primary.withOpacity(isTv ? 0.92 : 0.42)
                  : colors.outlineVariant.withOpacity(isTv ? 0.42 : 0.24),
              width: isCenter && isTv && _focus.hasFocus ? 2.6 : 1,
            ),
            boxShadow: isCenter
                ? [
                    BoxShadow(
                        color: colors.shadow.withOpacity(0.08),
                        blurRadius: 18,
                        offset: const Offset(0, 5))
                  ]
                : null,
          ),
          child: Row(
            children: [
              if (widget.isBatchMode) ...[Checkbox(value: isSel, visualDensity: VisualDensity.compact, onChanged: (_) => widget.onToggleSelect?.call(rule)), const SizedBox(width: 4)],
              HikerRuleAvatar(rule: rule, size: isTv ? (isCenter ? 54 : 48) : (compact ? (isCenter ? 36 : 32) : (isCenter ? 42 : 36)), borderRadius: 12),
              SizedBox(width: compact ? 8 : 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(rule.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: isTv
                                ? (isCenter ? 19 : 17)
                                : (isCenter ? 15 : 13),
                            fontWeight:
                                isCenter ? FontWeight.w700 : FontWeight.w600)),
                    const SizedBox(height: 3),
                    Text(
                        rule.author.isEmpty
                            ? (rule.group ?? '小程序')
                            : rule.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: isTv ? 14 : 11, color: theme.hintColor)),
                  ],
                ),
              ),
              if (isRunning)
                Container(
                  padding: EdgeInsets.symmetric(
                      horizontal: isTv ? 10 : (compact ? 5 : 8),
                      vertical: isTv ? 6 : 4),
                  decoration: BoxDecoration(
                      color: colors.primary.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(20)),
                  child: Text('运行中',
                      style: TextStyle(
                          fontSize: isTv ? 13 : 10,
                          color: colors.primary,
                          fontWeight: FontWeight.w700)),
                )
              else if (isCenter && widget.onMoreAction == null)
                Icon(Icons.play_circle_fill_rounded, color: colors.primary, size: 23),
              if (!widget.isBatchMode && widget.onMoreAction != null)
                SidebarRuleCardMoreButton(rule: rule, isCompact: false, onOpenMenu: () => widget.onMoreAction!(rule)),
            ],
          ),
        ),
      )),
    ]);
  }

  Widget _header(ThemeData theme, {bool showPosition = true}) {
    final isTv = DeviceProfile.isTv(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 8),
      child: Row(children: [
        Icon(Icons.apps_rounded,
            size: isTv ? 24 : 18, color: theme.colorScheme.primary),
        const SizedBox(width: 8),
        Text('选择小程序',
            style: (isTv
                    ? theme.textTheme.titleMedium
                    : theme.textTheme.titleSmall)
                ?.copyWith(fontWeight: FontWeight.w700)),
        if (showPosition) ...[
          const Spacer(),
          Text('${_center + 1} / ${widget.rules.length}',
              style: (isTv
                      ? theme.textTheme.bodyMedium
                      : theme.textTheme.bodySmall)
                  ?.copyWith(color: theme.hintColor)),
        ],
      ]),
    );
  }

  Widget _buildGrid(ThemeData theme, double availableWidth) {
    final groups = _groups;
    final cols = availableWidth >= 560 ? 3 : 2;
    return Column(children: [
      if (widget.showHeader) _header(theme, showPosition: false),
      Expanded(
        child: CustomScrollView(
          slivers: [
            for (final group in groups.entries) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: Text(group.key, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: theme.hintColor.withOpacity(0.9))),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                sliver: SliverGrid(
                  delegate: SliverChildBuilderDelegate((context, index) => _gridCard(context, group.value[index]), childCount: group.value.length),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    mainAxisExtent: 64,
                  ),
                ),
              ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 14)),
          ],
        ),
      ),
    ]);
  }

  Widget _buildCompactList(ThemeData theme) {
    final groups = _groups;
    return Column(children: [
      if (widget.showHeader) _header(theme, showPosition: false),
      Expanded(
        child: CustomScrollView(
          slivers: [
            for (final group in groups.entries) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                  child: Text(group.key, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: theme.hintColor)),
                ),
              ),
              SliverList(delegate: SliverChildBuilderDelegate((context, index) => _compactCard(context, group.value[index]), childCount: group.value.length)),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
          ],
        ),
      ),
    ]);
  }

  Widget _compactCard(BuildContext context, HikerRule rule) =>
      _buildPickerCard(context, rule, isCompact: true);

  Widget _gridCard(BuildContext context, HikerRule rule) =>
      _buildPickerCard(context, rule, isCompact: false);

  Widget _buildPickerCard(
    BuildContext context,
    HikerRule rule, {
    required bool isCompact,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final running = rule.id == widget.currentRule?.id;
    final inspected = rule.id == widget.inspectedRule?.id;
    final isSelected = widget.isBatchMode && widget.selectedRuleIds.contains(rule.id);
    final highlighted = isSelected || inspected || running;
    final hasMore = !widget.isBatchMode && widget.onMoreAction != null;
    final radius = BorderRadius.circular(isCompact ? 12 : 15);
    return Container(
      height: isCompact ? 62 : null,
      margin: isCompact ? const EdgeInsets.symmetric(horizontal: 7, vertical: 3) : null,
      decoration: BoxDecoration(
        color: isSelected
            ? colors.primary.withOpacity(0.11)
            : (inspected ? colors.primaryContainer.withOpacity(isCompact ? 0.82 : 0.78) : (running ? colors.primaryContainer.withOpacity(0.54) : colors.surface.withOpacity(isCompact ? 0.58 : 0.48))),
        borderRadius: radius,
        border: Border.all(
          color: highlighted ? colors.primary.withOpacity(isSelected || inspected ? 0.76 : 0.44) : colors.outlineVariant.withOpacity(isCompact ? 0.28 : 0.24),
        ),
      ),
      child: Row(children: [
        Expanded(
          child: TvFocusable(
            onTap: () => _handleCardTap(rule),
            borderRadius: radius,
            scaleMultiplier: 1.015,
            showFocusShadow: false,
            builder: (_, focused) => Padding(
              padding: EdgeInsets.fromLTRB(isCompact ? 8 : 9, isCompact ? 0 : 8, hasMore ? 2 : (isCompact ? 8 : 9), isCompact ? 0 : 8),
              child: Row(children: [
                if (widget.isBatchMode) ...[Checkbox(key: ValueKey('sidebar_rule_check_${rule.id}'), value: isSelected, visualDensity: VisualDensity.compact, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap, onChanged: (_) => widget.onToggleSelect?.call(rule)), const SizedBox(width: 2)],
                HikerRuleAvatar(rule: rule, size: 30, borderRadius: isCompact ? 9 : 10),
                SizedBox(width: isCompact ? 7 : 8),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Flexible(
                          child: Text(rule.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: isCompact ? 11.5 : 12, fontWeight: FontWeight.w700, color: focused ? colors.primary : null)),
                        ),
                        if (hasMore && running) ...[
                          const SizedBox(width: 4),
                          Container(width: 6, height: 6, decoration: BoxDecoration(color: colors.primary, shape: BoxShape.circle)),
                        ],
                      ]),
                      if (!isCompact) const SizedBox(height: 2),
                      Text(rule.author.isEmpty ? '小程序' : rule.author, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: isCompact ? 9.5 : 10, color: theme.hintColor)),
                    ],
                  ),
                ),
                if (!hasMore && running)
                  Icon(Icons.check_circle_rounded, color: colors.primary, size: isCompact ? 14 : 16)
                else if (!hasMore && inspected)
                  Icon(Icons.play_arrow_rounded, color: colors.primary, size: isCompact ? 16 : 18),
              ]),
            ),
          ),
        ),
        if (hasMore)
          Padding(
            padding: EdgeInsets.only(right: isCompact ? 2 : 3),
            child: SidebarRuleCardMoreButton(rule: rule, isCompact: isCompact, onOpenMenu: () => widget.onMoreAction!(rule)),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);
    if (widget.rules.isEmpty) {
      return Center(
          child: Text('未找到符合条件的小程序', style: TextStyle(color: theme.hintColor)));
    }
    return FeatureGuideAnchor(
      anchorId: FeatureGuideAnchors.sidebarAppsList,
      child: LayoutBuilder(builder: (context, constraints) {
      if (constraints.maxWidth < 340) return _buildCompactList(theme);
      if (!isTv || constraints.maxWidth < 600) return _buildGrid(theme, constraints.maxWidth);
      return Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: isTv ? 760 : 560),
          child: Column(children: [
            if (widget.showHeader) _header(theme),
            Expanded(
              child: Focus(
                focusNode: _focus,
                autofocus: widget.autofocus,
                onFocusChange: (_) => setState(() {}),
                onKeyEvent: _handleKey,
                child: ListWheelScrollView.useDelegate(
                  controller: _scroll,
                  itemExtent: isTv ? 112 : 88,
                  diameterRatio: 3.8,
                  perspective: 0.0015,
                  offAxisFraction: 0,
                  squeeze: 0.97,
                  physics: const FixedExtentScrollPhysics(),
                  onSelectedItemChanged: _centerItem,
                  childDelegate: ListWheelChildBuilderDelegate(
                    childCount: widget.rules.length,
                    builder: _item,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
              child:
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.swap_vert_rounded,
                    size: isTv ? 20 : 16, color: theme.hintColor),
                const SizedBox(width: 6),
                Text('滚动预览 · 点按打开',
                    style: (isTv
                            ? theme.textTheme.bodyMedium
                            : theme.textTheme.bodySmall)
                        ?.copyWith(color: theme.hintColor)),
              ]),
            ),
          ]),
        ),
      );
    }),
    );
  }
}
