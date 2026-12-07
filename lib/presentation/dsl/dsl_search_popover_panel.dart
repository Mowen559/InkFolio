import 'package:flutter/material.dart';

/// 胶囊搜索框悬浮联想与历史/热搜面板内容
class DslSearchPopoverPanel extends StatelessWidget {
  final String query;
  final bool showHistory;
  final bool loadingHot;
  final bool loadingSuggest;
  final List<String> history;
  final List<Map<String, String>> hotItems;
  final List<Map<String, String>> suggestItems;
  final ValueChanged<String> onSelectKeyword;
  final VoidCallback onClearHistory;

  const DslSearchPopoverPanel({
    super.key,
    required this.query,
    required this.showHistory,
    required this.loadingHot,
    required this.loadingSuggest,
    required this.history,
    required this.hotItems,
    required this.suggestItems,
    required this.onSelectKeyword,
    required this.onClearHistory,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
      child: query.isEmpty ? _buildEmptyPanel(theme, isDark) : _buildSuggestPanel(theme),
    );
  }

  Widget _buildEmptyPanel(ThemeData theme, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showHistory && history.isNotEmpty) ...[
          Row(
            children: [
              Text('历史搜索', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
              const Spacer(),
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: onClearHistory,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(Icons.delete_outline_rounded, size: 15, color: theme.hintColor),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: history.map((kw) {
              return InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => onSelectKeyword(kw),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(kw, style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurface.withAlpha(220))),
                ),
              );
            }).toList(),
          ),
          if (hotItems.isNotEmpty || loadingHot) const SizedBox(height: 14),
        ],
        if (loadingHot && hotItems.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 8),
                Text('正在获取热搜推荐...', style: TextStyle(fontSize: 12, color: theme.hintColor)),
              ],
            ),
          ),
        if (hotItems.isNotEmpty) ...[
          Text('热搜推荐', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
          const SizedBox(height: 6),
          for (var i = 0; i < hotItems.length; i++)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => onSelectKeyword(hotItems[i]['title']!),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 22,
                      child: Text(
                        '${i + 1}',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: i < 3 ? theme.colorScheme.primary : theme.hintColor,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        hotItems[i]['title']!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildSuggestPanel(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (loadingSuggest && suggestItems.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 8),
                Text('正在联想匹配...', style: TextStyle(fontSize: 12, color: theme.hintColor)),
              ],
            ),
          ),
        for (final item in suggestItems)
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => onSelectKeyword(item['title'] ?? ''),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
              child: Row(
                children: [
                  SizedBox(
                    width: 44,
                    child: (item['badge'] ?? '').isNotEmpty
                        ? Text(item['badge']!, style: TextStyle(fontSize: 11.5, color: theme.hintColor))
                        : Icon(Icons.search_rounded, size: 14, color: theme.hintColor),
                  ),
                  Expanded(
                    child: _buildHighlightedText(
                      item['title'] ?? '',
                      query,
                      theme.colorScheme.primary,
                      theme.colorScheme.onSurface,
                    ),
                  ),
                  if ((item['subtitle'] ?? '').isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text(
                        item['subtitle']!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildHighlightedText(String text, String query, Color highlightColor, Color normalColor) {
    final lowerText = text.toLowerCase();
    final lowerQuery = query.toLowerCase();
    final idx = lowerText.indexOf(lowerQuery);
    if (idx < 0 || query.isEmpty) {
      return Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: normalColor));
    }
    return RichText(
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: TextStyle(fontSize: 12.5, color: normalColor),
        children: [
          if (idx > 0) TextSpan(text: text.substring(0, idx)),
          TextSpan(
            text: text.substring(idx, idx + query.length),
            style: TextStyle(color: highlightColor, fontWeight: FontWeight.w600),
          ),
          if (idx + query.length < text.length) TextSpan(text: text.substring(idx + query.length)),
        ],
      ),
    );
  }
}
