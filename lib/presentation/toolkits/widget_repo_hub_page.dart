import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../core/network/http_client.dart';
import '../../core/toolkits/tmdb_toolkit_service.dart';
import '../../core/toolkits/widget_models.dart';
import '../../core/toolkits/widget_repository_store.dart';
import '../../core/toolkits/widget_sandbox_runner.dart';
import 'custom_page_editor_page.dart';
import 'tmdb_match_and_settings_sheet.dart';

/// 组件仓库与自定义页面管理工作台（全平台支持 QuickJS 运行 Forward / CapyPlayer 组件）
class WidgetRepoHubPage extends StatefulWidget {
  const WidgetRepoHubPage({super.key});

  @override
  State<WidgetRepoHubPage> createState() => _WidgetRepoHubPageState();
}

class _WidgetRepoHubPageState extends State<WidgetRepoHubPage> {
  List<ForwardWidgetEntry> _widgets = const [];
  List<CustomPageDef> _pages = const [];
  TmdbConfig _tmdbConfig = const TmdbConfig();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final w = await WidgetRepositoryStore.loadWidgets();
    final p = await WidgetRepositoryStore.loadCustomPages();
    final t = await TmdbToolkitService.loadConfig();
    if (mounted) {
      setState(() {
        _widgets = w;
        _pages = p;
        _tmdbConfig = t;
      });
    }
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: error ? Colors.red.shade700 : null),
    );
  }

  Future<void> _importFromUrl() async {
    final ctrl = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('从地址导入组件', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('支持单个 Forward / CapyPlayer .js 脚本直链或 JSON 组件仓库清单地址。', style: TextStyle(fontSize: 12.5)),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                decoration: InputDecoration(
                  labelText: '组件地址 (.js / .json)',
                  hintText: 'https://...',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()), child: const Text('导入')),
        ],
      ),
    );
    ctrl.dispose();
    if (url == null || url.isEmpty) return;

    setState(() => _busy = true);
    try {
      final list = await WidgetSandboxRunner.importFromUrl(AppHttpClient.instance.directDio, url);
      await _reload();
      _toast('成功导入 ${list.length} 个组件');
    } catch (e) {
      _toast('导入失败: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importFromFiles() async {
    final res = await FilePicker.pickFiles(type: FileType.any, allowMultiple: true, dialogTitle: '选择组件脚本 (.js / .json)');
    if (res == null || res.files.isEmpty) return;
    setState(() => _busy = true);
    var okCount = 0;
    var failCount = 0;
    try {
      for (final f in res.files) {
        final path = f.path;
        if (path == null || path.isEmpty) continue;
        try {
          final text = await File(path).readAsString();
          final entry = await WidgetSandboxRunner.parseAndInspectScript(text, sourceUrl: 'file://$path');
          await WidgetRepositoryStore.upsertWidget(entry);
          okCount++;
        } catch (_) {
          failCount++;
        }
      }
      await _reload();
      _toast('本地导入完成：成功 $okCount 个${failCount > 0 ? '，跳过无效 $failCount 个' : ''}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _testWidgetModule(ForwardWidgetEntry widget, WidgetModule mod) async {
    setState(() => _busy = true);
    try {
      final items = await WidgetSandboxRunner.runModule(widget, mod.functionName, dio: AppHttpClient.instance.directDio);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text('${widget.title} · ${mod.title} (${items.length} 条)'),
          content: SizedBox(
            width: 440,
            height: 320,
            child: items.isEmpty
                ? const Center(child: Text('返回结果为空'))
                : ListView.separated(
                    itemCount: items.length.clamp(0, 30),
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, idx) {
                      final it = items[idx];
                      return ListTile(
                        dense: true,
                        title: Text('${it['title'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${it['subtitle'] ?? it['badge'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                      );
                    },
                  ),
          ),
          actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('关闭'))],
        ),
      );
    } catch (e) {
      _toast('组件试跑失败: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openPageEditor([CustomPageDef? existing]) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => CustomPageEditorPage(initialPage: existing)));
    await _reload();
  }

  Widget _roundBadge(Color bg, IconData icon) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Icon(icon, size: 18, color: Colors.white),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('组件')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (_busy) const Padding(padding: EdgeInsets.only(bottom: 12), child: LinearProgressIndicator()),
              // 运行能力横幅（突破桌面限制，全端运行 QuickJS 沙箱）
              Card(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: _roundBadge(const Color(0xFF10B981), Icons.verified_rounded),
                  title: const Text('全端组件引擎已就绪（桌面与移动端通用）', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                  subtitle: const Text('已在跨端 QuickJS 沙箱内置 Widget.http / Widget.html / Widget.tmdb / Widget.storage，突破仅限安卓限制', style: TextStyle(fontSize: 12.5)),
                ),
              ),
              const SizedBox(height: 18),
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 8),
                child: Text('组件仓库', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: theme.hintColor)),
              ),
              Card(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                child: Column(
                  children: [
                    ListTile(
                      leading: _roundBadge(const Color(0xFF0A84FF), Icons.link_rounded),
                      title: const Text('从地址导入', style: TextStyle(fontWeight: FontWeight.w600)),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: _importFromUrl,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: _roundBadge(const Color(0xFF22C55E), Icons.description_rounded),
                      title: const Text('从本地文件导入', style: TextStyle(fontWeight: FontWeight.w600)),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: _importFromFiles,
                    ),
                    for (final w in _widgets) ...[
                      const Divider(height: 1),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${w.title} · v${w.version}${w.author.isNotEmpty ? ' (${w.author})' : ''}',
                                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                                  ),
                                ),
                                IconButton(
                                  tooltip: '删除组件',
                                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                                  onPressed: () async {
                                    await WidgetRepositoryStore.removeWidget(w.id);
                                    await _reload();
                                  },
                                ),
                              ],
                            ),
                            if (w.modules.isNotEmpty)
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final m in w.modules)
                                    ActionChip(
                                      label: Text('▶ ${m.title}', style: const TextStyle(fontSize: 12)),
                                      onPressed: () => _testWidgetModule(w, m),
                                    ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 8, 6, 18),
                child: Text(
                  '兼容 CapyPlayer / Forward 组件 (WidgetMetadata + 数据源函数)。组件运行在隔离 QuickJS 沙箱里，但仍可通过宿主网络访问外部接口，请只安装可信来源的组件。',
                  style: TextStyle(fontSize: 12, color: theme.hintColor, height: 1.45),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 8),
                child: Text('自定义页面', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: theme.hintColor)),
              ),
              Card(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                child: Column(
                  children: [
                    for (final page in _pages) ...[
                      ListTile(
                        leading: _roundBadge(const Color(0xFF475569), Icons.grid_view_rounded),
                        title: Text(page.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(page.summaryText, style: const TextStyle(fontSize: 12)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.delete_outline_rounded, size: 18),
                              onPressed: () async {
                                await WidgetRepositoryStore.removeCustomPage(page.id);
                                await _reload();
                              },
                            ),
                            const Icon(Icons.chevron_right_rounded),
                          ],
                        ),
                        onTap: () => _openPageEditor(page),
                      ),
                      const Divider(height: 1),
                    ],
                    ListTile(
                      leading: _roundBadge(const Color(0xFFF43F5E), Icons.add_rounded),
                      title: const Text('新建页面', style: TextStyle(fontWeight: FontWeight.w600)),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _openPageEditor(),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 8, 6, 18),
                child: Text(
                  '页面由一个个组件区域组成（轮播图、横滑海报、横屏卡片、网格），可在首页右上角/换源弹窗的“自定义组件”分组里一键切换。',
                  style: TextStyle(fontSize: 12, color: theme.hintColor),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 8),
                child: Text('TMDB 刮削工具包能力', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: theme.hintColor)),
              ),
              Card(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                child: Column(
                  children: [
                    ListTile(
                      leading: _roundBadge(const Color(0xFF6366F1), Icons.movie_filter_rounded),
                      title: const Text('TMDB 刮削凭据与代理设置', style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(_tmdbConfig.isConfigured ? '已配置 API Key (${_tmdbConfig.language})，组件 Widget.tmdb 与工具包共享可用' : '未配置 API Key（点击填入您自己的 v3/v4 Key）', style: const TextStyle(fontSize: 12)),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () async {
                        await TmdbMatchAndSettingsSheet.showSettingsDialog(context);
                        await _reload();
                      },
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: _roundBadge(const Color(0xFF8B5CF6), Icons.manage_search_rounded),
                      title: const Text('手动文件名刮削与 TMDB 匹配测试', style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: const Text('支持 SxxExx 剧集号与编码噪声词自动剥离清洗，并返回 TMDB 候选列表', style: TextStyle(fontSize: 12)),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => TmdbMatchAndSettingsSheet.showManualMatchDialog(context),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
