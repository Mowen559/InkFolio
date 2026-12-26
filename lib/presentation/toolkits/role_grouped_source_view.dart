import 'package:flutter/material.dart';
import '../../core/toolkits/dsl_resource_pack_store.dart';
import '../../core/toolkits/toolkit_models.dart';
import 'grouped_source_list.dart';

/// 通用四角色源治理桶（跨音乐 / 影视 / 小说 / 漫画 / 听书等所有小程序复用）
enum SourceRoleBucket { discover, search, resolve, enhance }

class RoleBucketMeta {
  final SourceRoleBucket bucket;
  final String title;
  final String subtitle;
  final IconData icon;

  const RoleBucketMeta({
    required this.bucket,
    required this.title,
    required this.subtitle,
    required this.icon,
  });
}

/// 按能力角色自动分组的通用源管理视图：
/// 1. 发现与榜单（discover）
/// 2. 搜索通道（search）—— 自动附带「解析接力：源A → 源B」动态链路提示
/// 3. 解析能力（resolve）—— 含音频脚本 / 解析线路 / 网盘挂载
/// 4. 增强插件（enhance）—— 弹幕、歌词、字幕、去广、环境依赖等
///
/// 空分组自动隐藏；分组内部继续复用 [GroupedSourceListView] 保持大订阅包可折叠与可搜索。
class RoleGroupedSourceView extends StatelessWidget {
  final List<ToolkitResourceEntry> entries;
  final List<DslResourcePack> packs;
  final Widget Function(List<ToolkitResourceEntry> list, int index) rowBuilder;
  final Future<void> Function() onChanged;
  final Future<void> Function(List<ToolkitResourceEntry> targets)? onProbeGroup;

  const RoleGroupedSourceView({
    super.key,
    required this.entries,
    required this.packs,
    required this.rowBuilder,
    required this.onChanged,
    this.onProbeGroup,
  });

  static const List<RoleBucketMeta> bucketMetas = [
    RoleBucketMeta(
      bucket: SourceRoleBucket.discover,
      title: '发现与榜单',
      subtitle: '首页推荐、榜单与分类浏览',
      icon: Icons.explore_outlined,
    ),
    RoleBucketMeta(
      bucket: SourceRoleBucket.search,
      title: '搜索通道',
      subtitle: '检索入口、站点与订阅源',
      icon: Icons.search_rounded,
    ),
    RoleBucketMeta(
      bucket: SourceRoleBucket.resolve,
      title: '解析能力',
      subtitle: '直链提取、解析脚本与网盘通道',
      icon: Icons.bolt_rounded,
    ),
    RoleBucketMeta(
      bucket: SourceRoleBucket.enhance,
      title: '增强插件',
      subtitle: '弹幕、歌词、字幕、去广等扩展',
      icon: Icons.extension_outlined,
    ),
  ];

  static bool _hasAnyRole(Set<String> roles, bool Function(String r) pred) => roles.any(pred);

  /// 纯函数：判定条目是否具备「解析能力」（同时参与「解析接力」链路展示）
  static bool isResolverCapable(ToolkitResourceEntry entry) {
    final kind = entry.kind.trim().toLowerCase();
    if (kind == 'audio_custom_script' ||
        kind == 'tvbox_parses' ||
        kind == 'tvbox_parse' ||
        entry.isNetdisk) {
      return true;
    }
    final roles = entry.effectiveRoles.map((r) => r.trim().toLowerCase()).toSet();
    return _hasAnyRole(
      roles,
      (r) =>
          r.endsWith('-resolver') ||
          r == 'stream-resolver' ||
          r == 'netdisk-provider' ||
          r == 'magnet-provider',
    );
  }

  /// 纯函数：按主职责将单条源归入唯一四角色桶（避免同一条目重复出现在两个分组中）
  static SourceRoleBucket classifyEntry(ToolkitResourceEntry entry) {
    final kind = entry.kind.trim().toLowerCase();
    final roles = entry.effectiveRoles.map((r) => r.trim().toLowerCase()).toSet();

    if (kind == 'audio_discover' ||
        _hasAnyRole(
          roles,
          (r) =>
              r.endsWith('-discover') ||
              r == 'catalog-provider' ||
              r == 'search-discovery' ||
              r == 'trending-provider',
        )) {
      return SourceRoleBucket.discover;
    }

    if (_hasAnyRole(
      roles,
      (r) =>
          r.endsWith('-search') ||
          r == 'searchable-source' ||
          r == 'pan-search-source' ||
          r == 'audiobook-source' ||
          r == 'novel-source' ||
          r == 'book-source' ||
          r == 'comic-source',
    )) {
      return SourceRoleBucket.search;
    }

    if (isResolverCapable(entry)) {
      return SourceRoleBucket.resolve;
    }

    if (kind == 'danmaku_api' ||
        kind == 'danmaku_rule' ||
        kind == 'hls_ad_rule' ||
        kind == 'tvbox_env_deps' ||
        kind == 'tvbox_repo_bookmarks' ||
        _hasAnyRole(
          roles,
          (r) =>
              r == 'danmaku-provider' ||
              r == 'lyrics-provider' ||
              r == 'subtitle-provider' ||
              r == 'metadata-provider' ||
              r == 'adblock-provider' ||
              r == 'ad-filter' ||
              r == 'tracker-provider' ||
              r == 'icon-provider' ||
              r == 'widget-provider' ||
              r == 'system-utility' ||
              r == 'tool-api',
        )) {
      return SourceRoleBucket.enhance;
    }

    return SourceRoleBucket.search;
  }

  /// 纯函数：将源列表切分为四角色有序分组（自动过滤空组）
  static List<({RoleBucketMeta meta, List<ToolkitResourceEntry> members})> partition(
    List<ToolkitResourceEntry> entries,
  ) {
    final buckets = <SourceRoleBucket, List<ToolkitResourceEntry>>{};
    for (final entry in entries) {
      buckets.putIfAbsent(classifyEntry(entry), () => <ToolkitResourceEntry>[]).add(entry);
    }
    return [
      for (final meta in bucketMetas)
        if ((buckets[meta.bucket] ?? const []).isNotEmpty)
          (meta: meta, members: buckets[meta.bucket]!),
    ];
  }

  /// 纯函数：计算当前应用生效的「解析接力」链路顺序（外部解析器优先于程序自带兜底通道）
  static List<ToolkitResourceEntry> activeResolverChain(List<ToolkitResourceEntry> entries) {
    final enabledResolvers = entries.where((e) => e.enabled && isResolverCapable(e)).toList();
    enabledResolvers.sort((a, b) {
      final extCmp = (a.isAppContributed ? 1 : 0).compareTo(b.isAppContributed ? 1 : 0);
      if (extCmp != 0) return extCmp;
      return a.sortOrder.compareTo(b.sortOrder);
    });
    return enabledResolvers;
  }

  static String formatRelaySummary(List<ToolkitResourceEntry> resolvers) {
    if (resolvers.isEmpty) return '解析接力：暂无已启用的解析源';
    const maxNames = 3;
    final shown = resolvers.take(maxNames).map((e) => e.title.trim()).join(' → ');
    return resolvers.length > maxNames
        ? '解析接力：$shown 等 ${resolvers.length} 条'
        : '解析接力：$shown';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final isDark = theme.brightness == Brightness.dark;
    final groups = partition(entries);
    final relayChain = activeResolverChain(entries);
    final relayText = formatRelaySummary(relayChain);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        for (var gIdx = 0; gIdx < groups.length; gIdx++) ...[
          if (gIdx > 0) const SizedBox(height: 16),
          _buildGroupSection(
            theme: theme,
            accent: accent,
            isDark: isDark,
            meta: groups[gIdx].meta,
            members: groups[gIdx].members,
            relayText: groups[gIdx].meta.bucket == SourceRoleBucket.search && relayChain.isNotEmpty
                ? relayText
                : null,
          ),
        ],
      ],
    );
  }

  Widget _buildGroupSection({
    required ThemeData theme,
    required Color accent,
    required bool isDark,
    required RoleBucketMeta meta,
    required List<ToolkitResourceEntry> members,
    String? relayText,
  }) {
    final usedPackIds = members.map((e) => e.packId.trim()).where((s) => s.isNotEmpty).toSet();
    final scopedPacks = usedPackIds.isEmpty
        ? const <DslResourcePack>[]
        : packs.where((p) => usedPackIds.contains(p.id)).toList(growable: false);
    final enabledCount = members.where((e) => e.enabled).length;

    return Column(
      key: ValueKey('source_role_group_${meta.bucket.name}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(meta.icon, size: 16, color: accent),
            const SizedBox(width: 6),
            Text(
              meta.title,
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
            ),
            const SizedBox(width: 6),
            Text(
              '$enabledCount/${members.length}',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: theme.hintColor),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                meta.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: theme.hintColor),
              ),
            ),
          ],
        ),
        if (relayText != null) ...[
          const SizedBox(height: 6),
          Container(
            key: const ValueKey('source_role_relay_summary'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: accent.withOpacity(isDark ? 0.16 : 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(Icons.alt_route_rounded, size: 14, color: accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    relayText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: accent),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        GroupedSourceListView(
          entries: members,
          packs: scopedPacks,
          onChanged: onChanged,
          onProbeGroup: onProbeGroup,
          rowBuilder: rowBuilder,
        ),
      ],
    );
  }
}
