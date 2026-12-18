import 'dart:async';

import 'package:flutter/material.dart';
import '../../../core/bootstrap/data_bootstrap_coordinator.dart';
import '../../../core/device/device_profile.dart';
import '../../components/tv_focusable_card.dart';
import '../../toolkits/data_bootstrap_wizard_page.dart';

/// 系统设置页「初始化数据与环境」入口卡片（免重复登录随时重跑或卸载分步向导）
class DataBootstrapTile extends StatefulWidget {
  final bool isDark;
  final DataBootstrapCoordinator? coordinatorOverride;
  final WidgetBuilder? wizardBuilderOverride;

  const DataBootstrapTile({
    super.key,
    required this.isDark,
    this.coordinatorOverride,
    this.wizardBuilderOverride,
  });

  @override
  State<DataBootstrapTile> createState() => _DataBootstrapTileState();
}

class _DataBootstrapTileState extends State<DataBootstrapTile> {
  late final DataBootstrapCoordinator _coord =
      widget.coordinatorOverride ?? DataBootstrapCoordinator.instance;

  @override
  void initState() {
    super.initState();
    _coord.addListener(_onChanged);
    unawaited(_ensureLoadedSafe());
  }

  @override
  void dispose() {
    _coord.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _ensureLoadedSafe() async {
    try {
      await _coord.ensureLoaded();
    } catch (_) {}
  }

  Future<void> _openWizard() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: widget.wizardBuilderOverride ?? (_) => const DataBootstrapWizardPage(),
      ),
    );
    await _ensureLoadedSafe();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);
    const iconColor = Colors.deepOrange;
    final doneCount = _coord.state.completedCount;
    final badgeText = _coord.isRunning
        ? '初始化中'
        : (doneCount > 0 ? '已装 $doneCount 项' : '单步引导');
    final subtitle = doneCount > 0
        ? '已完成 $doneCount 项初始化，点击可继续分步引导、补装能力底座或卸载'
        : '分步引导导入 TVBox / CatVod / Python / 海阔短口令与能力底座';

    return TvFocusable(
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: isTv ? 1.03 : 1.01,
      onTap: _openWizard,
      builder: (context, isFocused) {
        final cardBg = isFocused
            ? (widget.isDark
                ? theme.colorScheme.primary.withAlpha(55)
                : theme.colorScheme.primaryContainer.withAlpha(160))
            : (widget.isDark ? theme.colorScheme.surface : Colors.white);
        final cardBorder = isFocused
            ? Border.all(color: theme.colorScheme.primary, width: isTv ? 2.5 : 2.0)
            : Border.all(
                color: widget.isDark ? Colors.white12 : Colors.grey.withAlpha(50),
                width: 1.0,
              );
        final titleColor = isFocused
            ? (widget.isDark ? Colors.white : theme.colorScheme.primary)
            : theme.colorScheme.onSurface;
        final chevronColor = isFocused
            ? theme.colorScheme.primary
            : theme.colorScheme.onSurface.withAlpha(100);

        return Container(
          padding: EdgeInsets.symmetric(horizontal: isTv ? 20 : 16, vertical: isTv ? 16 : 14),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(14),
            border: cardBorder,
          ),
          child: Row(
            children: [
              Container(
                padding: EdgeInsets.all(isTv ? 12 : 10),
                decoration: BoxDecoration(
                  color: iconColor.withAlpha(isFocused ? 50 : 25),
                  borderRadius: BorderRadius.circular(isTv ? 12 : 10),
                ),
                child: Icon(Icons.rocket_launch_outlined, color: iconColor, size: isTv ? 28 : 24),
              ),
              SizedBox(width: isTv ? 16 : 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Flexible(
                        child: Text(
                          '初始化数据与环境',
                          style: TextStyle(
                            fontSize: isTv ? 17 : 15,
                            fontWeight: isFocused ? FontWeight.bold : FontWeight.w600,
                            color: titleColor,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: EdgeInsets.symmetric(horizontal: isTv ? 8 : 6, vertical: isTv ? 3 : 2),
                        decoration: BoxDecoration(
                          color: iconColor.withAlpha(isFocused ? 45 : 25),
                          borderRadius: BorderRadius.circular(isTv ? 6 : 4),
                          border: Border.all(
                            color: iconColor.withAlpha(isFocused ? 120 : 70),
                            width: isFocused ? 1.5 : 1.0,
                          ),
                        ),
                        child: Text(
                          badgeText,
                          style: TextStyle(fontSize: isTv ? 11 : 10, fontWeight: FontWeight.bold, color: iconColor),
                        ),
                      ),
                    ]),
                    SizedBox(height: isTv ? 6 : 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: isTv ? 13 : 12,
                        color: isFocused
                            ? theme.colorScheme.onSurface.withAlpha(190)
                            : theme.colorScheme.onSurface.withAlpha(140),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right, size: isTv ? 24 : 20, color: chevronColor),
            ],
          ),
        );
      },
    );
  }
}
