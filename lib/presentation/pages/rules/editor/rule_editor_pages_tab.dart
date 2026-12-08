import 'package:flutter/material.dart';
import '../../../../core/rules/hiker_rule_normalizer.dart';
import 'rule_code_fullscreen_editor.dart';
import 'rule_col_type_picker.dart';

/// 子页面 (pages) 增删改与单页脚本编辑标签页
class RuleEditorPagesTab extends StatefulWidget {
  final List<HikerSubPageDraft> pages;
  final ValueChanged<List<HikerSubPageDraft>> onPagesChanged;
  final ValueChanged<String>? onJumpToPage;

  const RuleEditorPagesTab({
    super.key,
    required this.pages,
    required this.onPagesChanged,
    this.onJumpToPage,
  });

  @override
  State<RuleEditorPagesTab> createState() => _RuleEditorPagesTabState();
}

class _RuleEditorPagesTabState extends State<RuleEditorPagesTab> {
  final TextEditingController _filterCtrl = TextEditingController();
  String _query = '';

  static const List<({String name, String path})> _quickPageSkeletons = [
    (name: '二级详情', path: 'erji'),
    (name: '搜索模块', path: 'search'),
    (name: '设置中心', path: 'setting'),
  ];

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pages = widget.pages;
    final cleanQ = _query.trim().toLowerCase();
    final filtered = <({int index, HikerSubPageDraft page})>[
      for (var i = 0; i < pages.length; i++)
        if (cleanQ.isEmpty ||
            pages[i].name.toLowerCase().contains(cleanQ) ||
            pages[i].path.toLowerCase().contains(cleanQ))
          (index: i, page: pages[i]),
    ];
    final availablePaths = pages.map((p) => p.path.trim()).where((p) => p.isNotEmpty).toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
          child: Row(
            children: [
              const Text('子页面 (pages)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              const SizedBox(width: 8),
              Text('${pages.length} 个', style: TextStyle(fontSize: 12, color: theme.hintColor)),
              const Spacer(),
              FilledButton.icon(
                key: const ValueKey('rule_add_page_btn'),
                onPressed: () => _openPageMetaDialog(context),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('新增子页面'),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 36,
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            scrollDirection: Axis.horizontal,
            children: [
              for (final preset in _quickPageSkeletons)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ActionChip(
                    label: Text('+ ${preset.name} (${preset.path})', style: const TextStyle(fontSize: 11.5)),
                    onPressed: () {
                      final next = List<HikerSubPageDraft>.from(pages)
                        ..add(HikerSubPageDraft(
                          name: preset.name,
                          path: preset.path,
                          url: 'hiker://page/${preset.path}',
                        ));
                      widget.onPagesChanged(next);
                    },
                  ),
                ),
            ],
          ),
        ),
        if (pages.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
            child: TextField(
              key: const ValueKey('rule_pages_filter_input'),
              controller: _filterCtrl,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search_rounded, size: 18),
                hintText: '过滤子页面名称或 path...',
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 16),
                        onPressed: () {
                          _filterCtrl.clear();
                          setState(() => _query = '');
                        },
                      )
                    : null,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        const SizedBox(height: 6),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    pages.isEmpty
                        ? '暂无子页面\n可使用 \$.require("path") 或 hiker://page/path 调用子页面脚本'
                        : '没有匹配「$_query」的子页面',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: theme.hintColor, fontSize: 13),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(14),
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, pos) {
                    final idx = filtered[pos].index;
                    final page = filtered[pos].page;
                    return Card(
                      margin: EdgeInsets.zero,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${page.name.isEmpty ? '未命名子页' : page.name}  ·  ${page.path}',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                  ),
                                ),
                                IconButton(
                                  tooltip: '编辑子页面代码',
                                  icon: const Icon(Icons.code_rounded, size: 19),
                                  onPressed: () async {
                                    final updated = await RuleCodeFullscreenEditor.open(
                                      context,
                                      fieldName: 'pages[${page.path}].rule',
                                      fieldLabel: '子页面: ${page.name} (${page.path})',
                                      initialCode: page.rule,
                                      availablePagePaths: availablePaths,
                                      onJumpToPage: widget.onJumpToPage,
                                    );
                                    if (updated != null) {
                                      final next = List<HikerSubPageDraft>.from(pages);
                                      next[idx] = page.copyWith(rule: updated);
                                      widget.onPagesChanged(next);
                                    }
                                  },
                                ),
                                IconButton(
                                  tooltip: '编辑子页面属性',
                                  icon: const Icon(Icons.tune_rounded, size: 19),
                                  onPressed: () => _openPageMetaDialog(context, editIndex: idx),
                                ),
                                IconButton(
                                  tooltip: '删除子页面',
                                  icon: const Icon(Icons.delete_outline, size: 19, color: Colors.redAccent),
                                  onPressed: () {
                                    final next = List<HikerSubPageDraft>.from(pages)..removeAt(idx);
                                    widget.onPagesChanged(next);
                                  },
                                ),
                              ],
                            ),
                            if (page.colType.isNotEmpty || page.url.isNotEmpty)
                              Text(
                                'url: ${page.url}   col_type: ${page.colType.isEmpty ? '继承' : page.colType}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                              ),
                            const SizedBox(height: 6),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.surfaceContainerHighest.withAlpha(110),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                page.rule.isEmpty ? '// 空脚本' : page.rule,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _openPageMetaDialog(BuildContext context, {int? editIndex}) async {
    final pages = widget.pages;
    final origin = editIndex != null ? pages[editIndex] : const HikerSubPageDraft(name: '', path: '');
    final nameCtrl = TextEditingController(text: origin.name);
    final pathCtrl = TextEditingController(text: origin.path);
    final urlCtrl = TextEditingController(
      text: origin.url.isEmpty ? 'hiker://page/' : origin.url,
    );
    final colCtrl = TextEditingController(text: origin.colType);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(editIndex == null ? '新增子页面' : '编辑子页面属性'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: '子页面名称 (name)', isDense: true),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: pathCtrl,
                decoration: const InputDecoration(labelText: '路径标识 (path) *', isDense: true),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: urlCtrl,
                decoration: const InputDecoration(labelText: '页面地址 (url)', isDense: true),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: colCtrl,
                decoration: InputDecoration(
                  labelText: '排版样式 (col_type)',
                  isDense: true,
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.grid_view_rounded, size: 18),
                    onPressed: () async {
                      final picked = await RuleColTypePicker.show(
                        ctx,
                        currentColType: colCtrl.text.trim(),
                      );
                      if (picked != null) colCtrl.text = picked;
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              if (pathCtrl.text.trim().isEmpty) return;
              Navigator.of(ctx).pop(true);
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final path = pathCtrl.text.trim();
      final draft = origin.copyWith(
        name: nameCtrl.text.trim().isEmpty ? path : nameCtrl.text.trim(),
        path: path,
        url: urlCtrl.text.trim().isEmpty ? 'hiker://page/$path' : urlCtrl.text.trim(),
        colType: colCtrl.text.trim(),
      );
      final next = List<HikerSubPageDraft>.from(pages);
      if (editIndex == null) {
        next.add(draft);
      } else {
        next[editIndex] = draft;
      }
      widget.onPagesChanged(next);
    }

    nameCtrl.dispose();
    pathCtrl.dispose();
    urlCtrl.dispose();
    colCtrl.dispose();
  }
}
