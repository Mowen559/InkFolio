import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/agent/host_capability_catalog.dart';
import '../../../../core/rules/hiker_rule_dev_guide.dart';

/// 中立内置墨海能力字典与规则开发速查手册弹窗（支持一键复制/插入片段，零内置站点脚本）
class RuleDevGuideSheet extends StatelessWidget {
  final ValueChanged<String>? onInsertSnippet;

  const RuleDevGuideSheet({super.key, this.onInsertSnippet});

  static Future<void> show(
    BuildContext context, {
    ValueChanged<String>? onInsertSnippet,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => RuleDevGuideSheet(onInsertSnippet: onInsertSnippet),
    );
  }

  @override
  Widget build(BuildContext context) {
    final guide = HikerRuleDevGuide.toGuidePayload();
    final globals = guide['globalsAndApis'] as Map<String, dynamic>;
    final ruleFields = guide['ruleFields'] as Map<String, dynamic>;
    final placeholders = ruleFields['placeholders'] as Map<String, dynamic>;

    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      maxChildSize: 0.95,
      minChildSize: 0.45,
      expand: false,
      builder: (ctx, scrollCtrl) => DefaultTabController(
        length: 4,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Row(
                children: [
                  const Icon(Icons.menu_book_outlined, size: 20),
                  const SizedBox(width: 8),
                  const Text('墨海能力字典与开发手册', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ),
            const TabBar(
              isScrollable: true,
              tabs: [
                Tab(text: '能力与组件库'),
                Tab(text: '全局变量与 API'),
                Tab(text: '常用片段'),
                Tab(text: '字段与占位符'),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _CapabilityKitTab(onInsertSnippet: onInsertSnippet),
                  ListView(
                    controller: scrollCtrl,
                    padding: const EdgeInsets.all(14),
                    children: [
                      const _SectionTitle('沙箱全局变量'),
                      for (final v in (globals['variables'] as List)) _CopyRow(text: v.toString()),
                      const SizedBox(height: 12),
                      const _SectionTitle('内置桥接函数'),
                      for (final fn in (globals['functions'] as List))
                        _CopyRow(
                          text: fn.toString(),
                          onInsert: onInsertSnippet == null
                              ? null
                              : () {
                                  onInsertSnippet!(fn.toString().split(' ').first);
                                  Navigator.of(ctx).pop();
                                },
                        ),
                    ],
                  ),
                  ListView.separated(
                    padding: const EdgeInsets.all(14),
                    itemCount: HikerRuleDevGuide.scriptSnippets.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final snip = HikerRuleDevGuide.scriptSnippets[idx];
                      return Card(
                        margin: EdgeInsets.zero,
                        child: ListTile(
                          title: Text(snip.label, style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold)),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(snip.description, style: const TextStyle(fontSize: 12)),
                              const SizedBox(height: 4),
                              Text(
                                snip.code.replaceAll('\n', ' '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                              ),
                            ],
                          ),
                          trailing: TextButton(
                            onPressed: () {
                              if (onInsertSnippet != null) {
                                onInsertSnippet!(snip.code);
                                Navigator.of(ctx).pop();
                              } else {
                                Clipboard.setData(ClipboardData(text: snip.code));
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  SnackBar(content: Text('已复制片段 ${snip.label}')),
                                );
                              }
                            },
                            child: Text(onInsertSnippet != null ? '插入' : '复制'),
                          ),
                        ),
                      );
                    },
                  ),
                  ListView(
                    padding: const EdgeInsets.all(14),
                    children: [
                      const _SectionTitle('URL 占位符'),
                      for (final e in placeholders.entries)
                        _CopyRow(text: '${e.key} ：${e.value}'),
                      const SizedBox(height: 12),
                      const _SectionTitle('多维筛选扩展字段'),
                      for (final f in (ruleFields['filterFields'] as List))
                        _CopyRow(text: f.toString()),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.bold,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}

class _CopyRow extends StatelessWidget {
  final String text;
  final VoidCallback? onInsert;
  const _CopyRow({required this.text, this.onInsert});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: SelectableText(
              text,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
            ),
          ),
          if (onInsert != null)
            TextButton(onPressed: onInsert, child: const Text('插入', style: TextStyle(fontSize: 12))),
        ],
      ),
    );
  }
}

class _CapabilityKitTab extends StatefulWidget {
  final ValueChanged<String>? onInsertSnippet;
  const _CapabilityKitTab({this.onInsertSnippet});

  @override
  State<_CapabilityKitTab> createState() => _CapabilityKitTabState();
}

class _CapabilityKitTabState extends State<_CapabilityKitTab> {
  String _category = 'ui';

  @override
  Widget build(BuildContext context) {
    final catalog = HostCapabilityCatalog.query(category: _category);
    final entries = <Map<String, String>>[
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
            'mode': 'first-success',
          }),
        },
      if (_category == 'guide') ...[
        {
          'tag': '能力注入',
          'title': '声明 contributes.providers + exports',
          'summary': '在工具包或规则顶层声明 roles、contributes.providers 与 exports.pipelines，供其他规则按角色调度。',
          'snippet': const JsonEncoder.withIndent('  ').convert({
            'roles': ['stream-resolver'],
            'contributes': {
              'providers': [
                {'id': 'my-resolver', 'role': 'stream-resolver', 'pipeline': 'resolveSharePlay', 'priority': 90}
              ],
            },
            'exports': {'pipelines': {'resolveSharePlay': {'description': '解析可播放直链'}}},
          }),
        },
        {
          'tag': '能力引用',
          'title': '管道中使用 callRole / callProvider',
          'summary': 'callRole 按角色自动匹配已安装服务；callProvider 按固定 ID 调用。',
          'snippet': const JsonEncoder.withIndent('  ').convert({
            'op': 'callRole',
            'role': 'stream-resolver',
            'pipeline': 'resolveSharePlay',
            'params': {'url': '\${item.url}'},
            'fallback': '\${item.url}',
          }),
        },
        {
          'tag': '组件引用',
          'title': '页面中使用 BlockRef 引用通用组件库',
          'summary': '在 pages.*.root 直接引用 poster-grid 等标准积木并覆盖标题/列数/数据绑定。',
          'snippet': const JsonEncoder.withIndent('  ').convert({
            'id': 'home_posters',
            'type': 'BlockRef',
            'props': {'block': 'poster-grid', 'title': '最新热门', 'columns': {'desktop': 6, 'mobile': 3}},
            'bind': '\${state.items}',
          }),
        },
        {
          'tag': '跨包组件',
          'title': '跨规则动态引用 provider:* 小组件与插槽',
          'summary': '直接引用已安装提供方导出的纯声明式小组件，支持 props.props 覆写、children/Slot 注入与 style 合并。',
          'snippet': const JsonEncoder.withIndent('  ').convert({
            'id': 'ext_sec',
            'type': 'BlockRef',
            'props': {
              'block': 'provider:toolkit-ui-blocks-hub:block:nav-section-header',
              'props': {'title': '精选栏目'},
            },
            'style': {'marginTop': 12},
            'children': [
              {'id': 'ext_meta', 'type': 'BlockRef', 'props': {'block': 'provider:toolkit-ui-blocks-hub:block:media-meta-strip'}},
            ],
          }),
        },
      ],
    ];

    const tabs = [
      ('ui', '通用组件积木'),
      ('guide', '注入与引用'),
      ('hiker_api', '扩展宿主函数'),
      ('dsl_primitive', 'DSL 原语'),
      ('role_provider', '已装服务'),
    ];

    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
          child: Row(
            children: [
              for (final t in tabs)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(t.$2, style: const TextStyle(fontSize: 12)),
                    selected: _category == t.$1,
                    onSelected: (_) => setState(() => _category = t.$1),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: entries.isEmpty
              ? const Center(child: Text('当前分类暂无条目（可先安装对应工具包小程序）', style: TextStyle(fontSize: 12.5)))
              : ListView.separated(
                  padding: const EdgeInsets.all(14),
                  itemCount: entries.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, idx) {
                    final item = entries[idx];
                    final snip = item['snippet'] ?? '';
                    return Card(
                      margin: EdgeInsets.zero,
                      child: ListTile(
                        title: Text('${item['title']} [${item['tag']}]', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold)),
                        subtitle: Text('${item['summary']}\n$snip', maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5)),
                        trailing: TextButton(
                          onPressed: () {
                            if (widget.onInsertSnippet != null) {
                              widget.onInsertSnippet!(snip);
                              Navigator.of(ctx).pop();
                            } else {
                              Clipboard.setData(ClipboardData(text: snip));
                              ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('已复制 ${item['title']}')));
                            }
                          },
                          child: Text(widget.onInsertSnippet != null ? '插入' : '复制'),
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
