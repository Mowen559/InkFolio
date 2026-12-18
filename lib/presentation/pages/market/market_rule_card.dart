import 'package:flutter/material.dart';
import '../../../core/market/market_rule_item.dart';
import '../../components/tv_focusable_card.dart';
import 'market_capability_tags.dart';

/// 规则仓库单条规则卡片（兼容桌面宽栏与侧边栏手机窄列，底部历史版本与状态按钮单行紧凑排布）
class MarketRuleCard extends StatelessWidget {
  final MarketRuleItem item;
  final bool isInstalled;
  final bool hasUpdate;
  final bool isInstalling;
  final bool busy;
  final VoidCallback? onInstall;
  final VoidCallback? onPickHistory;

  const MarketRuleCard({
    super.key,
    required this.item,
    required this.isInstalled,
    required this.hasUpdate,
    this.isInstalling = false,
    this.busy = false,
    this.onInstall,
    this.onPickHistory,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final canTriggerAction = (!isInstalled || hasUpdate) && !busy;

    return TvFocusableCard(
      onTap: canTriggerAction ? onInstall : null,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 290;
          final actionButton = _buildActionButton(compact: isNarrow);
          final iconBox = Container(
            width: isNarrow ? 34 : 42,
            height: isNarrow ? 34 : 42,
            decoration: BoxDecoration(color: cs.primary.withOpacity(0.12), borderRadius: BorderRadius.circular(10)),
            child: Center(
              child: Text(
                item.category.trim().isNotEmpty ? item.category.trim().characters.first : '规',
                style: TextStyle(fontSize: isNarrow ? 15 : 18, fontWeight: FontWeight.bold, color: cs.primary),
              ),
            ),
          );
          final metaCol = Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        item.title,
                        style: TextStyle(fontSize: isNarrow ? 13.5 : 15, fontWeight: FontWeight.bold),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(6)),
                      child: Text('v${item.version}', style: TextStyle(fontSize: 10.5, color: cs.onSecondaryContainer)),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  '作者: ${item.author} · 分类: ${item.category}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: theme.hintColor),
                ),
              ],
            ),
          );

          return Container(
            padding: EdgeInsets.all(isNarrow ? 10 : 14),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withOpacity(0.35),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: theme.dividerColor.withOpacity(0.12)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    iconBox,
                    SizedBox(width: isNarrow ? 8 : 12),
                    metaCol,
                    if (!isNarrow) ...[const SizedBox(width: 8), actionButton],
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  item.description,
                  style: TextStyle(fontSize: 12, color: theme.textTheme.bodyMedium?.color?.withOpacity(0.85), height: 1.35),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (item.roles.isNotEmpty || item.isCapabilityBase) ...[
                  const SizedBox(height: 6),
                  MarketCapabilityTags(roles: item.roles, isCapabilityBase: item.isCapabilityBase),
                ],
                if (item.versions.length > 1 || isNarrow) ...[
                  const SizedBox(height: 6),
                  if (isNarrow)
                    _buildNarrowFooterRow(actionButton)
                  else
                    _buildHistoryVersionButton(compact: false),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildNarrowFooterRow(Widget actionButton) {
    return Row(
      children: [
        if (item.versions.length > 1)
          Flexible(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: _buildHistoryVersionButton(compact: true),
              ),
            ),
          )
        else
          const Spacer(),
        const SizedBox(width: 6),
        actionButton,
      ],
    );
  }

  Widget _buildHistoryVersionButton({required bool compact}) {
    return TextButton.icon(
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 6, vertical: 2),
        minimumSize: const Size(0, 28),
      ),
      icon: Icon(Icons.history_rounded, size: compact ? 14 : 15),
      label: Text('历史版本 (${item.versions.length})', style: TextStyle(fontSize: compact ? 11 : 11.5)),
      onPressed: busy ? null : onPickHistory,
    );
  }

  Widget _buildActionButton({required bool compact}) {
    final pad = EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: compact ? 5 : 8);
    final minSize = compact ? const Size(0, 28) : null;
    final tapTarget = compact ? MaterialTapTargetSize.shrinkWrap : null;
    final iconSize = compact ? 14.0 : 16.0;
    final labelStyle = compact ? const TextStyle(fontSize: 11.5) : null;

    if (isInstalling) {
      return SizedBox(
        width: compact ? 64 : 84,
        height: compact ? 28 : 34,
        child: const Center(child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }
    if (hasUpdate) {
      return FilledButton.tonalIcon(
        style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, minimumSize: minSize, tapTargetSize: tapTarget, padding: pad),
        icon: Icon(Icons.system_update_alt_rounded, size: iconSize),
        onPressed: busy ? null : onInstall,
        label: Text('更新', style: labelStyle),
      );
    }
    if (isInstalled) {
      return OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          minimumSize: minSize,
          tapTargetSize: tapTarget,
          padding: pad,
          disabledForegroundColor: Colors.green.withOpacity(0.75),
          side: BorderSide(color: Colors.green.withOpacity(0.35)),
        ),
        icon: Icon(Icons.check_circle_outline, size: iconSize, color: Colors.green.withOpacity(0.75)),
        label: Text('已导入', style: labelStyle),
        onPressed: null,
      );
    }
    return FilledButton.icon(
      style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, minimumSize: minSize, tapTargetSize: tapTarget, padding: pad),
      icon: Icon(Icons.download_rounded, size: iconSize),
      onPressed: busy ? null : onInstall,
      label: Text('一键导入', style: labelStyle),
    );
  }
}
