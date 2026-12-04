import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../components/tv_focusable_card.dart';
import 'reader_tv_helper.dart';

/// 漫画阅读器话数选集底部弹窗 (ComicEpisodesSheet)
class ComicEpisodesSheet {
  ComicEpisodesSheet._();

  static Future<void> show(
    BuildContext context, {
    required List<Map<String, dynamic>> episodes,
    required int currentIndex,
    required ValueChanged<int> onSelectEpisode,
  }) {
    bool didInitialScroll = false;
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent &&
                (event.logicalKey == LogicalKeyboardKey.escape ||
                    event.logicalKey == LogicalKeyboardKey.goBack)) {
              Navigator.pop(ctx);
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: DraggableScrollableSheet(
            initialChildSize: 0.65,
            maxChildSize: 0.9,
            minChildSize: 0.35,
            expand: false,
            builder: (_, sheetScrollController) {
              if (!didInitialScroll && currentIndex >= 6) {
                didInitialScroll = true;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (sheetScrollController.hasClients) {
                    final target = ((currentIndex ~/ 3) * 56.0 - 84.0)
                        .clamp(0.0, sheetScrollController.position.maxScrollExtent);
                    sheetScrollController.jumpTo(target);
                  }
                });
              }
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '选集 (共 ${episodes.length} 话)',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                        ),
                        ReaderTvIconButton(
                          icon: Icons.close,
                          color: Colors.white70,
                          tooltip: '关闭选集',
                          onTap: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1, color: Colors.white12),
                  Expanded(
                    child: GridView.builder(
                      controller: sheetScrollController,
                      padding: const EdgeInsets.all(16),
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childAspectRatio: 2.2,
                      ),
                      itemCount: episodes.length,
                      itemBuilder: (_, idx) {
                        final ep = episodes[idx];
                        final isCurrent = idx == currentIndex;
                        final epTitle = ep['title']?.toString() ?? '${idx + 1}';

                        return TvFocusable(
                          autoFocus: isCurrent || (currentIndex < 0 && idx == 0),
                          focusBorderColor: Colors.amberAccent,
                          borderRadius: BorderRadius.circular(8),
                          scaleMultiplier: 1.05,
                          onTap: () {
                            Navigator.pop(ctx);
                            onSelectEpisode(idx);
                          },
                          builder: (_, isFocused) => Container(
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: isCurrent
                                  ? Theme.of(context).colorScheme.primary
                                  : (isFocused ? Colors.white24 : Colors.white10),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: isCurrent
                                    ? Theme.of(context).colorScheme.primary
                                    : (isFocused ? Colors.amberAccent : Colors.white12),
                              ),
                            ),
                            child: Text(
                              epTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isCurrent || isFocused ? FontWeight.bold : FontWeight.normal,
                                color: isCurrent || isFocused ? Colors.white : Colors.white70,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}
