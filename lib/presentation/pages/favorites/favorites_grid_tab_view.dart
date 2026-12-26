import 'package:flutter/material.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/dsl/dsl_favorite_replay_helper.dart';
import '../../../core/dsl/dsl_history_favorite_bridge.dart';
import '../../../domain/models/rule.dart';
import '../../components/hiker_image.dart';
import '../../components/hiker_rich_text.dart';
import '../../components/tv_focusable_card.dart';
import 'media_cover_thumbnail.dart';

/// 我的收藏网格视图页签
class FavoritesGridTabView extends StatelessWidget {
  final List<Map<String, dynamic>> favorites;
  final Map<String, HikerRule> rulesByTitle;
  final ValueChanged<String> onRemoveFavorite;
  final VoidCallback onRefresh;

  const FavoritesGridTabView({
    super.key,
    required this.favorites,
    required this.rulesByTitle,
    required this.onRemoveFavorite,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    if (favorites.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.redAccent.withOpacity(0.08),
                ),
                child: const Icon(Icons.favorite_border_rounded, size: 38, color: Colors.redAccent),
              ),
              const SizedBox(height: 16),
              const Text('暂无收藏条目', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              Text(
                '在影视详情或阅读器中点击爱心图标，即可随时重温精彩',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
              ),
            ],
          ),
        ),
      );
    }

    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final crossCount = w < 260 ? 2 : (w < 460 ? 3 : (w < 700 ? 4 : (isTv ? 6 : 5)));
        return GridView.builder(
          padding: EdgeInsets.symmetric(horizontal: w < 260 ? 10 : (isExpanded ? 20 : 12), vertical: 12),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossCount,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 0.65,
          ),
          itemCount: favorites.length,
      itemBuilder: (ctx, idx) {
        final item = favorites[idx];
        final title = HikerRichText.getPlainText(item['title']?.toString() ?? '未知影片');
        final picUrl = MediaCoverThumbnail.resolveCoverUrl(item);
        final ruleTitle = item['rule_title']?.toString() ?? '默认';
        final detailUrl = item['detail_url']?.toString() ?? '';

        return TvFocusable(
          onTap: () => DslHistoryFavoriteBridge.openFavoriteEntry(
            context,
            item,
            title: title,
            ruleTitle: ruleTitle,
            detailUrl: detailUrl,
            picUrl: picUrl,
            matchedRule: rulesByTitle[ruleTitle],
            fallbackIndex: idx,
          ).then((_) => onRefresh()),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: picUrl.isEmpty &&
                              DslFavoriteReplayHelper.isAudioFavoriteEntry(
                                detailUrl: detailUrl,
                                title: title,
                                matchedRule: rulesByTitle[ruleTitle],
                              )
                          ? Container(
                              color: Theme.of(context).colorScheme.primaryContainer.withOpacity(0.45),
                              child: Center(
                                child: Icon(
                                  Icons.music_note_rounded,
                                  size: 32,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                              ),
                            )
                          : HikerImage(
                              imageUrl: picUrl,
                              fit: BoxFit.cover,
                            ),
                    ),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Material(
                        color: Colors.black.withOpacity(0.5),
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => onRemoveFavorite(item['id'].toString()),
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.favorite, color: Colors.redAccent, size: 17),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
              Text(
                ruleTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor),
              ),
            ],
          ),
        );
      },
        );
      },
    );
  }
}
