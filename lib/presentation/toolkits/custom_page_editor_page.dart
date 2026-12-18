import 'package:flutter/material.dart';
import '../../core/network/http_client.dart';
import '../../core/toolkits/dsl_widget_tmdb_router.dart';
import '../../core/toolkits/widget_models.dart';
import '../../core/toolkits/widget_repository_store.dart';

/// 自定义页面区块组装器（支持轮播图 / 横滑海报 / 横屏卡片 / 网格，绑定 Forward 组件或 TMDB 数据源）
class CustomPageEditorPage extends StatefulWidget {
  final CustomPageDef? initialPage;

  const CustomPageEditorPage({super.key, this.initialPage});

  @override
  State<CustomPageEditorPage> createState() => _CustomPageEditorPageState();
}

class _CustomPageEditorPageState extends State<CustomPageEditorPage> {
  late final TextEditingController _titleCtrl;
  late List<CustomPageSection> _sections;
  List<ForwardWidgetEntry> _widgets = const [];
  List<Map<String, dynamic>> _previewSections = const [];
  bool _previewing = false;

  @override
  void initState() {
    super.initState();
    final init = widget.initialPage;
    _titleCtrl = TextEditingController(text: init?.title ?? '新页面');
    _sections = List<CustomPageSection>.from(init?.sections ?? const []);
    _loadWidgets();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadWidgets() async {
    final list = await WidgetRepositoryStore.loadWidgets();
    if (mounted) setState(() => _widgets = list);
  }

  CustomPageDef _buildDraft() {
    final title = _titleCtrl.text.trim().isEmpty ? '新页面' : _titleCtrl.text.trim();
    final id = widget.initialPage?.id ?? 'page_${DateTime.now().millisecondsSinceEpoch}';
    return CustomPageDef(
      id: id,
      title: title,
      sections: _sections,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<void> _save({bool runPreview = false}) async {
    final page = _buildDraft();
    await WidgetRepositoryStore.upsertCustomPage(page);
    if (!mounted) return;
    if (!runPreview) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已保存自定义页面「${page.title}」')));
      Navigator.of(context).pop(page);
      return;
    }
    setState(() => _previewing = true);
    try {
      final secs = await DslWidgetTmdbRouter.loadCustomPageSections(page.id, dio: AppHttpClient.instance.directDio);
      if (mounted) setState(() => _previewSections = secs);
    } finally {
      if (mounted) setState(() => _previewing = false);
    }
  }

  Future<void> _addOrEditSection({int? editIndex}) async {
    final existing = editIndex != null ? _sections[editIndex] : null;
    final titleCtrl = TextEditingController(text: existing?.title ?? '热门推荐轮播');
    final maxCtrl = TextEditingController(text: '${existing?.maxItems ?? 10}');
    var style = existing?.style ?? CustomSectionStyles.carousel;
    var sourceKind = existing?.sourceKind ?? (_widgets.isNotEmpty ? 'widget' : 'tmdb');
    var tmdbEndpoint = existing?.tmdbEndpoint ?? 'trending_all';
    var selectedWidgetId = existing?.widgetId.isNotEmpty == true ? existing!.widgetId : (_widgets.isNotEmpty ? _widgets.first.id : '');
    var selectedFn = existing?.moduleFunction ?? '';
    final paramControllers = <String, TextEditingController>{};

    void syncParamControllers() {
      for (final c in paramControllers.values) {
        c.dispose();
      }
      paramControllers.clear();
      final w = _widgets.where((e) => e.id == selectedWidgetId).firstOrNull;
      if (w == null) return;
      if (selectedFn.isEmpty && w.modules.isNotEmpty) selectedFn = w.modules.first.functionName;
      final mod = w.modules.where((m) => m.functionName == selectedFn).firstOrNull;
      if (mod == null) return;
      for (final p in mod.params) {
        final initVal = existing?.params[p.name]?.toString() ?? p.value;
        paramControllers[p.name] = TextEditingController(text: initVal);
      }
    }

    syncParamControllers();

    final savedSec = await showDialog<CustomPageSection>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final currentWidget = _widgets.where((e) => e.id == selectedWidgetId).firstOrNull;
          final currentMod = currentWidget?.modules.where((m) => m.functionName == selectedFn).firstOrNull;

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: Text(existing == null ? '添加组件区块' : '编辑组件区块', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: titleCtrl,
                      decoration: InputDecoration(labelText: '区块标题', border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)), isDense: true),
                    ),
                    const SizedBox(height: 10),
                    _buildSectionDropdown(
                      label: '展示形式',
                      value: style,
                      items: const [
                        (CustomSectionStyles.carousel, '轮播图（焦点横幅）'),
                        (CustomSectionStyles.posterRow, '横滑海报（3:4 竖版）'),
                        (CustomSectionStyles.landscapeRow, '横屏卡片（16:9 剧照）'),
                        (CustomSectionStyles.grid, '多列网格'),
                        (CustomSectionStyles.rankedList, '榜单排行列表'),
                      ],
                      onChanged: (v) {
                        if (v != null) setLocal(() => style = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    _buildSectionDropdown(
                      label: '数据源类型',
                      value: sourceKind,
                      items: const [
                        ('widget', '已导入组件仓库模块 (Forward / Capy)'),
                        ('tmdb', 'TMDB 刮削工具包模块'),
                      ],
                      onChanged: (v) {
                        if (v != null) setLocal(() => sourceKind = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    if (sourceKind == 'tmdb')
                      _buildSectionDropdown(
                        label: 'TMDB 数据维度',
                        value: tmdbEndpoint,
                        items: const [
                          ('trending_all', 'TMDB 今日流行总榜'),
                          ('trending_movie', 'TMDB 今日热门电影'),
                          ('trending_tv', 'TMDB 今日热门剧集'),
                          ('discover_movie', 'TMDB 高分电影发现'),
                          ('discover_tv', 'TMDB 高分剧集发现'),
                        ],
                        onChanged: (v) {
                          if (v != null) setLocal(() => tmdbEndpoint = v);
                        },
                      ),
                    if (sourceKind == 'widget') ...[
                      if (_widgets.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Text('组件仓库为空，请先返回上一页导入 .js 组件，或切换为 TMDB 数据源。', style: TextStyle(fontSize: 12.5, color: Colors.orange)),
                      )
                      else ...[
                        _buildSectionDropdown(
                          label: '选择组件',
                          value: selectedWidgetId.isNotEmpty ? selectedWidgetId : null,
                          items: [for (final w in _widgets) (w.id, '${w.title} (v${w.version})')],
                          onChanged: (v) {
                            if (v == null) return;
                            setLocal(() {
                              selectedWidgetId = v;
                              selectedFn = '';
                              syncParamControllers();
                            });
                          },
                        ),
                        const SizedBox(height: 10),
                        if (currentWidget != null && currentWidget.modules.isNotEmpty)
                          _buildSectionDropdown(
                            label: '导出模块函数',
                            value: selectedFn.isNotEmpty ? selectedFn : null,
                            items: [for (final m in currentWidget.modules) (m.functionName, '${m.title} (${m.functionName})')],
                            onChanged: (v) {
                              if (v == null) return;
                              setLocal(() {
                                selectedFn = v;
                                syncParamControllers();
                              });
                            },
                          ),
                        if (currentMod != null)
                          for (final p in currentMod.params) ...[
                            const SizedBox(height: 8),
                            if (p.enumOptions.isNotEmpty)
                              _buildSectionDropdown(
                                label: p.title,
                                value: paramControllers[p.name]?.text.isNotEmpty == true ? paramControllers[p.name]!.text : p.enumOptions.first['value'],
                                items: [for (final o in p.enumOptions) (o['value'] ?? '', o['title'] ?? o['value'] ?? '')],
                                onChanged: (v) => paramControllers[p.name]?.text = v ?? '',
                              )
                            else
                              TextField(
                                controller: paramControllers[p.name],
                                decoration: InputDecoration(labelText: p.title, hintText: p.description, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)), isDense: true),
                              ),
                          ],
                      ],
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: maxCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: '最大展示条数', border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)), isDense: true),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
              FilledButton(
                onPressed: () {
                  final paramsMap = <String, dynamic>{};
                  for (final entry in paramControllers.entries) {
                    if (entry.value.text.trim().isNotEmpty) paramsMap[entry.key] = entry.value.text.trim();
                  }
                  Navigator.of(ctx).pop(CustomPageSection(
                    id: existing?.id ?? 'sec_${DateTime.now().millisecondsSinceEpoch}',
                    title: titleCtrl.text.trim().isEmpty ? CustomSectionStyles.labelOf(style) : titleCtrl.text.trim(),
                    style: style,
                    sourceKind: sourceKind,
                    widgetId: selectedWidgetId,
                    moduleFunction: selectedFn,
                    tmdbEndpoint: tmdbEndpoint,
                    params: paramsMap,
                    maxItems: int.tryParse(maxCtrl.text.trim()) ?? 12,
                  ));
                },
                child: const Text('确定'),
              ),
            ],
          );
        },
      ),
    );
    titleCtrl.dispose();
    maxCtrl.dispose();
    for (final c in paramControllers.values) {
      c.dispose();
    }
    if (savedSec == null) return;
    setState(() {
      if (editIndex != null) {
        _sections[editIndex] = savedSec;
      } else {
        _sections.add(savedSec);
      }
    });
  }

  Widget _buildSectionDropdown({
    required String label,
    required String? value,
    required List<(String, String)> items,
    required ValueChanged<String?> onChanged,
  }) {
    return DropdownButtonFormField<String>(
      value: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        isDense: true,
      ),
      items: [
        for (final item in items)
          DropdownMenuItem(
            value: item.$1,
            child: Text(item.$2, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('自定义页面编排'),
        actions: [
          TextButton.icon(onPressed: () => _save(runPreview: true), icon: const Icon(Icons.play_arrow_rounded, size: 18), label: const Text('保存并试跑')),
          FilledButton(onPressed: () => _save(), child: const Text('保存返回')),
          const SizedBox(width: 12),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextField(
            controller: _titleCtrl,
            decoration: InputDecoration(
              labelText: '自定义页面名称（显示在换源弹窗"自定义组件"分组）',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              const Expanded(child: Text('组件区块列表', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
              FilledButton.tonalIcon(
                onPressed: () => _addOrEditSection(),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('添加区块'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_sections.isEmpty)
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    Text('尚未添加组件区块', style: TextStyle(fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface)),
                    const SizedBox(height: 6),
                    Text('点击右上角"添加区块"，选择轮播图 / 横滑海报等样式并绑定组件模块或 TMDB', style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
                  ],
                ),
              ),
            )
          else
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Column(
                children: [
                  for (var i = 0; i < _sections.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    ListTile(
                      leading: CircleAvatar(child: Text('${i + 1}')),
                      title: Text(_sections[i].title, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text('${CustomSectionStyles.labelOf(_sections[i].style)} · ${_sections[i].sourceKind == 'tmdb' ? 'TMDB (${_sections[i].tmdbEndpoint})' : '组件 ${_sections[i].moduleFunction}'} · 上限 ${_sections[i].maxItems} 条'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (i > 0)
                            IconButton(
                              icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                              onPressed: () => setState(() {
                                final item = _sections.removeAt(i);
                                _sections.insert(i - 1, item);
                              }),
                            ),
                          IconButton(icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _addOrEditSection(editIndex: i)),
                          IconButton(icon: const Icon(Icons.delete_outline_rounded, size: 18), onPressed: () => setState(() => _sections.removeAt(i))),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (_previewing) const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
          if (_previewSections.isNotEmpty) ...[
            const SizedBox(height: 20),
            const Text('试跑区块预览', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            for (final sec in _previewSections) ...[
              Text('${(sec['section'] as Map?)?['title'] ?? ''} (${sec['styleLabel'] ?? ''})', style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              SizedBox(
                height: 140,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: (sec['items'] is List ? (sec['items'] as List).length : 0),
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (_, idx) {
                    final item = (sec['items'] as List)[idx] as Map;
                    final cover = '${item['cover'] ?? ''}';
                    return SizedBox(
                      width: 96,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: cover.isNotEmpty
                                  ? Image.network(cover, width: 96, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(color: theme.colorScheme.surfaceContainerHighest))
                                  : Container(color: theme.colorScheme.surfaceContainerHighest, alignment: Alignment.center, child: const Icon(Icons.widgets_outlined)),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text('${item['title'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5)),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
            ],
          ],
        ],
      ),
    );
  }
}
