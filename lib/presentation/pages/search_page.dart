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
        title: TextField(
          controller: _searchController,
          autofocus: !isTv,
          decoration: InputDecoration(
            hintText: widget.rule != null
                ? '在「${widget.rule!.title}」中搜索...'
                : '输入关键词搜索...',
            border: InputBorder.none,
          ),
          onSubmitted: _performSearch,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.search),
            tooltip: '搜索',
            onPressed: () => _performSearch(_searchController.text),
          ),
        ],
      ),
      body: _isSearching
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text('搜索出错: $_error'))
              : _searchResults.isEmpty
                  ? Center(
                      child: Text(
                        '在「${widget.rule?.title ?? '当前规则'}」中搜索内容',
                        style: const TextStyle(color: Colors.grey),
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
