import 'package:flutter/material.dart';
import '../../../core/player/danmaku/dynamic_danmaku_plugin_coordinator.dart';

/// 动态弹幕小程序筛选与首选优先级栏
class DanmakuPluginFilterBar extends StatelessWidget {
  final List<DanmakuInjectedPluginInfo> plugins;
  final String selectedProviderId;
  final bool applying;
  final ValueChanged<String> onSelectProvider;
  final ValueChanged<DanmakuInjectedPluginInfo> onSetPreferred;
  final ValueChanged<DanmakuInjectedPluginInfo> onToggleEnabled;
  final VoidCallback onAutoRematch;
  final VoidCallback onImportXml;

  const DanmakuPluginFilterBar({
    super.key,
    required this.plugins,
    required this.selectedProviderId,
    required this.applying,
    required this.onSelectProvider,
    required this.onSetPreferred,
    required this.onToggleEnabled,
    required this.onAutoRematch,
    required this.onImportXml,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selectedPlugin = selectedProviderId == 'all'
        ? null
        : plugins.where((p) => p.providerId == selectedProviderId).firstOrNull;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              if (plugins.isNotEmpty) ...[
                ChoiceChip(
                  label: const Text('全部插件', style: TextStyle(fontSize: 12)),
                  selected: selectedProviderId == 'all',
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => onSelectProvider('all'),
                ),
                const SizedBox(width: 6),
              ],
              for (final p in plugins) ...[
                ChoiceChip(
                  label: Text(
                    '${p.isPreferred ? '★ ' : ''}${p.displayName}${p.isEnabled ? '' : ' (已停用)'}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  selected: selectedProviderId == p.providerId,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => onSelectProvider(p.providerId),
                ),
                const SizedBox(width: 6),
              ],
              TextButton.icon(
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: applying ? null : onAutoRematch,
                icon: const Icon(Icons.auto_fix_high_rounded, size: 15),
                label: const Text('自动识别', style: TextStyle(fontSize: 12)),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: applying ? null : onImportXml,
                icon: const Icon(Icons.upload_file_rounded, size: 15),
                label: const Text('导入XML', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
        if (selectedPlugin != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Text(
                  selectedPlugin.isPreferred ? '已设为默认首选弹幕源' : '可设为默认首选或切换启用状态',
                  style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                ),
                const Spacer(),
                TextButton(
                  onPressed: applying || selectedPlugin.isPreferred
                      ? null
                      : () => onSetPreferred(selectedPlugin),
                  child: Text(selectedPlugin.isPreferred ? '当前首选' : '设为默认优先', style: const TextStyle(fontSize: 12)),
                ),
                TextButton(
                  onPressed: applying ? null : () => onToggleEnabled(selectedPlugin),
                  child: Text(selectedPlugin.isEnabled ? '停用' : '启用', style: const TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 动态插件弹幕候选列表（支持可展开剧目与直装分集）
class DanmakuCandidateList extends StatelessWidget {
  final List<DanmakuPluginSearchCandidate> candidates;
  final DanmakuPluginSearchCandidate? expandedParent;
  final bool hasPlugins;
  final bool scrollableInside;
  final VoidCallback onBackFromExpanded;
  final ValueChanged<DanmakuPluginSearchCandidate> onTapCandidate;

  const DanmakuCandidateList({
    super.key,
    required this.candidates,
    required this.expandedParent,
    required this.hasPlugins,
    this.scrollableInside = true,
    required this.onBackFromExpanded,
    required this.onTapCandidate,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (candidates.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            hasPlugins
                ? '点击「搜索」检索已注入的弹幕小程序，或点击「自动识别」/「导入XML」'
                : '当前尚未安装外部弹幕小程序（自动识别将使用内置默认兜底，也可从规则仓库安装或「导入XML」）',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: theme.hintColor),
          ),
        ),
      );
    }

    final listView = ListView.separated(
      shrinkWrap: true,
      physics: scrollableInside ? null : const NeverScrollableScrollPhysics(),
      itemCount: candidates.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (_, idx) {
        final item = candidates[idx];
        final isEp = !item.expandable && item.episodeTitle.isNotEmpty;
        final primaryText = isEp ? item.episodeTitle : item.title;
        final secondaryText = isEp
            ? '${item.title}${item.subtitle.isNotEmpty ? ' · ${item.subtitle}' : ''}'
            : (item.subtitle.isNotEmpty ? item.subtitle : (item.expandable ? '点击查看该源分集弹幕' : '点击装载弹幕'));

        return ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          title: Text(primaryText, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: secondaryText.isNotEmpty
              ? Text(secondaryText, maxLines: 1, overflow: TextOverflow.ellipsis)
              : null,
          trailing: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 140),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      item.sourceLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: theme.colorScheme.primary),
                    ),
                  ),
                ),
                if (item.expandable) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right_rounded, size: 18, color: theme.hintColor),
                ],
              ],
            ),
          ),
          onTap: () => onTapCandidate(item),
        );
      },
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (expandedParent != null)
          InkWell(
            onTap: onBackFromExpanded,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withOpacity(0.08),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(Icons.arrow_back_ios_new_rounded, size: 14, color: theme.colorScheme.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '返回上一级 · ${expandedParent!.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: theme.colorScheme.primary),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (scrollableInside) Flexible(child: listView) else listView,
      ],
    );
  }
}
