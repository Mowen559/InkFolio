import 'package:flutter/material.dart';
import '../../../core/market/community_plaza_service.dart';
import '../../../domain/models/rule.dart';
import 'market_plaza_card.dart';
import 'plaza_comment_tile.dart';

/// 规则分享按作者分组聚合的数据模型
class PlazaAuthorGroup {
  final int ownerUserId;
  final String ownerUsername;
  final String? ownerAvatar;
  final int followerCount;
  final List<PlazaRuleCard> cards;

  const PlazaAuthorGroup({
    required this.ownerUserId,
    required this.ownerUsername,
    required this.ownerAvatar,
    required this.followerCount,
    required this.cards,
  });

  int get totalLikes => cards.fold(0, (s, c) => s + c.likeCount);
  int get totalComments => cards.fold(0, (s, c) => s + c.commentCount);
  int get totalDownloads => cards.fold(0, (s, c) => s + c.downloadCount);

  static List<PlazaAuthorGroup> groupByAuthor(List<PlazaRuleCard> cards) {
    final map = <int, List<PlazaRuleCard>>{};
    for (final c in cards) {
      map.putIfAbsent(c.ownerUserId, () => <PlazaRuleCard>[]).add(c);
    }
    return map.entries.map((entry) {
      final first = entry.value.first;
      return PlazaAuthorGroup(
        ownerUserId: entry.key,
        ownerUsername: first.ownerUsername,
        ownerAvatar: first.ownerAvatar,
        followerCount: first.followerCount,
        cards: entry.value,
      );
    }).toList();
  }
}

/// 按作者收敛展示的规则分享列表：默认折叠为作者汇总卡，点击对应作者展开其分享规则列表
class PlazaAuthorGroupList extends StatelessWidget {
  final List<PlazaRuleCard> cards;
  final Set<int> expandedAuthorIds;
  final bool autoExpandAll;
  final bool groupByAuthor;
  final bool embedded;
  final int? importingId;
  final bool Function(PlazaRuleCard card) isMineCard;
  final ValueChanged<int> onToggleAuthor;
  final ValueChanged<PlazaRuleCard> onTapCard;
  final ValueChanged<PlazaRuleCard> onQuickImport;
  final ValueChanged<HikerRule>? onOpenRule;

  const PlazaAuthorGroupList({
    super.key,
    required this.cards,
    required this.expandedAuthorIds,
    required this.autoExpandAll,
    this.groupByAuthor = true,
    required this.embedded,
    required this.importingId,
    required this.isMineCard,
    required this.onToggleAuthor,
    required this.onTapCard,
    required this.onQuickImport,
    this.onOpenRule,
  });

  @override
  Widget build(BuildContext context) {
    if (!groupByAuthor) {
      return ListView.separated(
        padding: EdgeInsets.symmetric(horizontal: embedded ? 8 : 16, vertical: 8),
        itemCount: cards.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (_, idx) {
          final card = cards[idx];
          return MarketPlazaCard(
            card: card,
            isMine: isMineCard(card),
            importing: importingId == card.id,
            onTapCard: () => onTapCard(card),
            onQuickImport: () => onQuickImport(card),
          );
        },
      );
    }
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final groups = PlazaAuthorGroup.groupByAuthor(cards);

    return ListView.separated(
      padding: EdgeInsets.symmetric(horizontal: embedded ? 8 : 16, vertical: 8),
      itemCount: groups.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, idx) {
        final group = groups[idx];
        final isExpanded = autoExpandAll || expandedAuthorIds.contains(group.ownerUserId);

        return Material(
          color: cs.surfaceContainerHighest.withOpacity(0.28),
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                key: ValueKey('plaza_author_group_${group.ownerUserId}'),
                onTap: () => onToggleAuthor(group.ownerUserId),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  child: Row(
                    children: [
                      PlazaUserAvatar(
                        avatarUrl: group.ownerAvatar,
                        displayName: group.ownerUsername,
                        radius: 15,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    group.ownerUsername,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: cs.primary.withOpacity(0.12),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    '${group.cards.length} 条',
                                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: cs.primary),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${group.followerCount} 粉丝 · 赞 ${group.totalLikes} · 评 ${group.totalComments} · 导 ${group.totalDownloads}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11, color: theme.hintColor),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        isExpanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                        size: 20,
                        color: theme.hintColor,
                      ),
                    ],
                  ),
                ),
              ),
              if (isExpanded)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  child: Column(
                    children: [
                      for (var i = 0; i < group.cards.length; i++) ...[
                        if (i > 0) const SizedBox(height: 6),
                        MarketPlazaCard(
                          card: group.cards[i],
                          isMine: isMineCard(group.cards[i]),
                          importing: importingId == group.cards[i].id,
                          onTapCard: () => onTapCard(group.cards[i]),
                          onQuickImport: () => onQuickImport(group.cards[i]),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
