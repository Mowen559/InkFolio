import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/reader/txt_content_processor.dart';
import '../../../domain/models/reader_theme.dart';
import 'reader_tv_helper.dart';

/// TXT 阅读器可检索章节目录抽屉组件
class TxtChapterDrawer extends StatefulWidget {
  final List<TxtChapter> chapters;
  final int currentChapterIndex;
  final ReaderThemeConfig theme;
  final ValueChanged<int> onSelectChapter;

  const TxtChapterDrawer({
    super.key,
    required this.chapters,
    required this.currentChapterIndex,
    required this.theme,
    required this.onSelectChapter,
  });

  @override
  State<TxtChapterDrawer> createState() => _TxtChapterDrawerState();
}

class _TxtChapterDrawerState extends State<TxtChapterDrawer> {
  final TextEditingController _searchController = TextEditingController();
  String _keyword = '';
  bool _reversed = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final isTv = DeviceProfile.isTv(context);
    var filtered = TxtContentProcessor.filterChapters(widget.chapters, _keyword);
    if (_reversed) {
      filtered = filtered.reversed.toList();
    }

    return Drawer(
      backgroundColor: theme.background,
      child: Focus(
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.escape ||
                  event.logicalKey == LogicalKeyboardKey.goBack)) {
            Navigator.of(context).pop();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 10, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '目录 (共 ${widget.chapters.length} 章)',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: theme.textColor),
                      ),
                    ),
                    ReaderTvIconButton(
                      tooltip: _reversed ? '恢复正序' : '倒序排列',
                      icon: Icons.swap_vert_rounded,
                      color: theme.textColor,
                      size: 21,
                      onTap: () => setState(() => _reversed = !_reversed),
                    ),
                    ReaderTvIconButton(
                      tooltip: '关闭目录',
                      icon: Icons.close_rounded,
                      color: theme.textColor,
                      size: 21,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: TextField(
                  controller: _searchController,
                  style: TextStyle(color: theme.textColor, fontSize: 13.5),
                  decoration: InputDecoration(
                    hintText: '搜索章节标题关键字...',
                    hintStyle: TextStyle(color: theme.textColor.withAlpha(115), fontSize: 13),
                    prefixIcon: Icon(Icons.search_rounded, size: 19, color: theme.textColor.withAlpha(150)),
                    suffixIcon: _keyword.isNotEmpty
                        ? IconButton(
                            icon: Icon(Icons.clear_rounded, size: 17, color: theme.textColor),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _keyword = '');
                            },
                          )
                        : null,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    filled: true,
                    fillColor: theme.barColor.withAlpha(180),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onChanged: (val) => setState(() => _keyword = val),
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: filtered.isEmpty
                    ? Center(
                        child: Text(
                          '未找到匹配「$_keyword」的章节',
                          style: TextStyle(color: theme.textColor.withAlpha(140), fontSize: 13),
                        ),
                      )
                    : ListView.builder(
                        itemCount: filtered.length,
                        itemBuilder: (ctx, idx) {
                          final ch = filtered[idx];
                          final isSelected = ch.index == widget.currentChapterIndex;
                          return ReaderTvChapterListTile(
                            title: ch.title,
                            isSelected: isSelected,
                            theme: theme,
                            autoFocus: isTv && isSelected,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              widget.onSelectChapter(ch.index);
                            },
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
