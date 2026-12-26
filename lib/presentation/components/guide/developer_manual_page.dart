import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/agent/host_capability_catalog.dart';
import '../../../core/rules/manual/developer_manual_dsl_sections.dart';
import '../../../core/rules/manual/developer_manual_hiker_sections.dart';
import '../../../core/rules/manual/developer_manual_models.dart';
import 'developer_manual_section_view.dart';

/// 客户端内置离线开发者手册页面（融合海阔全景 + DeepPage DSL v1/v2/v3 + 能力字典）
class DeveloperManualPage extends StatefulWidget {
  final ManualTabId initialTab;

  const DeveloperManualPage({
    super.key,
    this.initialTab = ManualTabId.overview,
  });

  static Future<void> open(
    BuildContext context, {
    ManualTabId initialTab = ManualTabId.overview,
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DeveloperManualPage(initialTab: initialTab),
      ),
    );
  }

  @override
  State<DeveloperManualPage> createState() => _DeveloperManualPageState();
}

class _DeveloperManualPageState extends State<DeveloperManualPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  String _capCategory = 'ui';

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(
      length: ManualTabId.values.length,
      vsync: this,
      initialIndex: widget.initialTab.index,
    );
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  List<ManualSection> _sectionsFor(ManualTabId tab) => switch (tab) {
        ManualTabId.overview => DeveloperManualDslSections.overviewSections,
        ManualTabId.hiker => DeveloperManualHikerSections.sections,
        ManualTabId.dslV1 => DeveloperManualDslSections.dslV1Sections,
        ManualTabId.dslV2 => DeveloperManualDslSections.dslV2Sections,
        ManualTabId.dslV3 => DeveloperManualDslSections.dslV3Sections,
        ManualTabId.capabilities => const [],
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('开发者手册'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(96),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: TextField(
                  key: const ValueKey('dev_manual_search_input'),
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _query = v.trim()),
                  decoration: InputDecoration(
                    hintText: '搜索字段、算子、API、组件名或迁移关键词...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 16),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                          )
                        : null,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
              TabBar(
                controller: _tabCtrl,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [
                  for (final tab in ManualTabId.values)
                    Tab(
                      key: ValueKey('dev_manual_tab_${tab.name}'),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(tab.icon, size: 15),
                          const SizedBox(width: 5),
                          Text(tab.label),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      body: TabBarView(
        controller: _tabCtrl,
        children: [
          for (final tab in ManualTabId.values)
            tab == ManualTabId.capabilities
                ? _buildCapabilitiesTab(theme, colors)
                : _buildSectionsTab(theme, tab),
        ],
      ),
    );
  }

  Widget _buildSectionsTab(ThemeData theme, ManualTabId tab) {
    final matched = _sectionsFor(tab)
        .where((s) => s.matchesQuery(_query))
        .toList(growable: false);
    if (matched.isEmpty) {
      return Center(
        child: Text(
          '当前分区未找到匹配「$_query」的内容',
          style: TextStyle(fontSize: 13, color: theme.hintColor),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
      itemCount: matched.length,
      itemBuilder: (_, idx) => DeveloperManualSectionView(section: matched[idx]),
    );
  }

  Widget _buildCapabilitiesTab(ThemeData theme, ColorScheme colors) {
    const categories = [
      ('ui', '通用 UI 积木'),
      ('hiker_api', '扩展宿主函数'),
      ('dsl_primitive', 'DSL 原语'),
      ('role_provider', '已装角色服务'),
    ];
    final catalog = HostCapabilityCatalog.query(category: _capCategory);
    final raw = <Map<String, String>>[
      for (final x in (catalog['uiBlocks'] as List).whereType<Map>())
        {'tag': 'UI积木', 'title': '${x['title']}', 'summary': '${x['summary']}', 'snippet': '${x['snippet']}'},
      for (final x in (catalog['hikerHostApis'] as List).whereType<Map>())
        {'tag': '扩展API', 'title': '${x['title']}', 'summary': '${x['summary']}', 'snippet': '${x['snippet']}'},
      for (final x in (catalog['dslPrimitives'] as List).whereType<Map>())
        {'tag': 'DSL原语', 'title': '${x['title']}', 'summary': '${x['summary']}', 'snippet': '${x['snippet']}'},
      for (final x in (catalog['installedRoleProviders'] as List).whereType<Map>())
        {
          'tag': '${x['role']}',
          'title': '${x['providerId']}.${x['pipeline']}',
          'summary': '${x['description']}',
          'snippet': const JsonEncoder.withIndent('  ').convert({
            'op': 'callRole',
            'role': x['role'],
            'pipeline': x['pipeline'],
          }),
        },
    ];
    final q = _query.toLowerCase();
    final filtered = q.isEmpty
        ? raw
        : raw.where((e) => '${e['title']} ${e['summary']} ${e['snippet']}'.toLowerCase().contains(q)).toList();

    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
          child: Row(
            children: [
              for (final cat in categories)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(cat.$2, style: const TextStyle(fontSize: 12)),
                    selected: _capCategory == cat.$1,
                    onSelected: (_) => setState(() => _capCategory = cat.$1),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    '暂无匹配能力条目',
                    style: TextStyle(fontSize: 13, color: theme.hintColor),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, idx) {
                    final item = filtered[idx];
                    final snip = item['snippet'] ?? '';
                    return Card(
                      margin: EdgeInsets.zero,
                      elevation: 0,
                      color: colors.surfaceContainerHighest.withOpacity(0.28),
                      child: ListTile(
                        title: Text(
                          '${item['title']}  [${item['tag']}]',
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${item['summary']}\n$snip',
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.copy_rounded, size: 17),
                          tooltip: '复制示例片段',
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: snip));
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(content: Text('已复制 ${item['title']}')),
                            );
                          },
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
