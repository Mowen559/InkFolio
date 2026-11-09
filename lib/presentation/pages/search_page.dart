import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/col_type.dart';
import '../../core/engine/js_engine.dart';
import '../../core/router/hiker_action.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import '../components/col_type_resolver.dart';

/// 移动端与 TV 端通用聚合搜索页面 (全自适应栅格展示)
class SearchPage extends StatefulWidget {
  final HikerRule? rule;

  const SearchPage({super.key, this.rule});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final TextEditingController _searchController = TextEditingController();
  List<RuleItem> _searchResults = [];
  bool _isSearching = false;
  String? _error;

  Future<void> _performSearch(String keyword) async {
    if (keyword.trim().isEmpty || widget.rule == null) return;

    setState(() {
      _isSearching = true;
      _error = null;
    });

    final engine = HikerJsEngine(rule: widget.rule!);
    try {
      await engine.initSandbox(
        currentUrl: widget.rule!.searchUrl ?? 'hiker://empty',
        page: 1,
        keyword: keyword,
      );

      String searchCode = widget.rule!.searchFind ?? '';
      if (searchCode.isEmpty) {
        searchCode = "\$.require('search').searchOne(MY_RULE, '$keyword', 1)";
      }
      if (searchCode.startsWith('js:')) searchCode = searchCode.substring(3);

      engine.jsRuntime.evaluate('''
        (async function() {
          try {
            $searchCode
          } catch(e) {
            setResult([{ title: '⚠️ 搜索失败: ' + e.message, col_type: 'text_center_1' }]);
          }
        })();
      ''');

      setState(() {
        _isSearching = false;
      });
    } catch (e) {
      setState(() {
        _error = e.toString();
        _isSearching = false;
      });
    } finally {
      engine.dispose();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);

    return Scaffold(
      appBar: AppBar(
        title: Container(
          height: 44,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceVariant.withOpacity(0.6),
            borderRadius: BorderRadius.circular(22),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Icon(Icons.search_rounded, size: 20, color: Theme.of(context).hintColor),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _searchController,
                  autofocus: !isTv,
                  decoration: InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                    hintText: widget.rule != null
                        ? '在「${widget.rule!.title}」中搜索...'
                        : '输入影片、小说或关键词...',
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                  ),
                  onSubmitted: _performSearch,
                  onChanged: (v) => setState(() {}),
                ),
              ),
              if (_searchController.text.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: () {
                    _searchController.clear();
                    setState(() {});
                  },
                ),
            ],
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                padding: const EdgeInsets.symmetric(horizontal: 16),
              ),
              onPressed: () => _performSearch(_searchController.text),
              child: const Text('搜索'),
            ),
          ),
        ],
      ),
      body: _isSearching
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: Theme.of(context).colorScheme.primary),
                  const SizedBox(height: 16),
                  Text('全网聚合深度检索中...', style: TextStyle(fontSize: 13, color: Theme.of(context).hintColor)),
                ],
              ),
            )
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.search_off_rounded, size: 48, color: Colors.amber),
                        const SizedBox(height: 12),
                        Text('搜索未获得结果: $_error', textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).hintColor)),
                      ],
                    ),
                  ),
                )
              : _searchResults.isEmpty
                  ? Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: Theme.of(context).colorScheme.primary.withOpacity(0.08),
                              ),
                              child: Icon(Icons.saved_search_rounded, size: 36, color: Theme.of(context).colorScheme.primary),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              '在「${widget.rule?.title ?? '当前视界'}」中搜索',
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '支持多源影片、影视剧集、连载小说与海阔视界资源',
                              style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
                            ),
                            const SizedBox(height: 24),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              alignment: WrapAlignment.center,
                              children: ['热门电影', '热播电视剧', '玄幻修真', '国创动漫'].map((tag) {
                                return ActionChip(
                                  label: Text(tag, style: const TextStyle(fontSize: 12)),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                  onPressed: () {
                                    _searchController.text = tag;
                                    _performSearch(tag);
                                  },
                                );
                              }).toList(),
                            ),
                          ],
                        ),
                      ),
                    )
                  : Padding(
                      padding: EdgeInsets.symmetric(horizontal: isTv ? 24 : 12, vertical: 8),
                      child: StaggeredGrid.count(
                        crossAxisCount: isTv ? 120 : (isExpanded ? 80 : 60),
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        children: _searchResults.map((item) {
                          int span = item.colType.spanCount;
                          if (isTv) {
                            span = (span * 2).clamp(20, 120);
                          } else if (isExpanded) {
                            span = ((span * 80) ~/ 60).clamp(20, 80);
                          }
                          return StaggeredGridTile.fit(
                            crossAxisCellCount: span,
                            child: ColTypeResolver.buildItemWidget(
                              context: context,
                              item: item,
                              onTap: () {
                                HikerActionDispatcher.dispatchClick(
                                  context: context,
                                  item: item,
                                  rule: widget.rule!,
                                  onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v),
                                  onRefresh: () {},
                                  onPlayVideo: (url, title) {
                                    Navigator.of(context).pushNamed(
                                      '/player',
                                      arguments: {
                                        'videoUrl': url,
                                        'title': title,
                                        'ruleTitle': widget.rule?.title,
                                        'detailUrl': item.url,
                                      },
                                    );
                                  },
                                );
                              },
                            ),
                          );
                        }).toList(),
                      ),
                    ),
    );
  }
}
