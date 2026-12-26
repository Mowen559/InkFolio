import 'package:deepcloud_mobile/core/market/community_plaza_service.dart';
import 'package:deepcloud_mobile/presentation/pages/market/plaza_author_group_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

PlazaRuleCard _card({
  required int id,
  required int ownerId,
  required String ownerName,
  required String title,
  int likes = 1,
  int comments = 0,
  int downloads = 5,
}) =>
    PlazaRuleCard(
      id: id,
      ownerUserId: ownerId,
      ownerUsername: ownerName,
      visibility: 'PUBLIC',
      fileType: 'SHORT_TOKEN',
      category: 'video',
      title: title,
      summary: '',
      activeShareCode: 'CODE$id',
      shareUri: 'dccloud://CODE$id',
      authorPrice: 0,
      totalInkCost: 1,
      downloadCount: downloads,
      likeCount: likes,
      commentCount: comments,
      followerCount: 3,
      staleWarning: false,
      staleDays: 0,
      likedByMe: false,
      followedByMe: false,
      unlockedByMe: false,
      ownedByMe: false,
    );

void main() {
  testWidgets('groups rules by author and expands on tap', (tester) async {
    final cards = [
      _card(id: 1, ownerId: 100, ownerName: 'admin', title: '苹果影视', likes: 2, comments: 1, downloads: 10),
      _card(id: 2, ownerId: 100, ownerName: 'admin', title: '书音FM听书', likes: 1, comments: 1, downloads: 5),
      _card(id: 3, ownerId: 200, ownerName: 'SXZMLRY', title: '看电影短剧', likes: 4, comments: 0, downloads: 8),
    ];
    final expanded = <int>{};

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (_, setState) => MaterialApp(
          home: Scaffold(
            body: PlazaAuthorGroupList(
              cards: cards,
              expandedAuthorIds: expanded,
              autoExpandAll: false,
              embedded: true,
              importingId: null,
              isMineCard: (_) => false,
              onToggleAuthor: (id) => setState(() {
                if (!expanded.add(id)) expanded.remove(id);
              }),
              onTapCard: (_) {},
              onQuickImport: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 默认收敛为作者汇总卡
    expect(find.text('admin'), findsOneWidget);
    expect(find.text('2 条'), findsOneWidget);
    expect(find.text('SXZMLRY'), findsOneWidget);
    expect(find.text('1 条'), findsOneWidget);
    expect(find.text('苹果影视'), findsNothing);
    expect(find.text('看电影短剧'), findsNothing);

    // 点击 admin 展开其名下全部规则
    await tester.tap(find.byKey(const ValueKey('plaza_author_group_100')));
    await tester.pumpAndSettle();
    expect(find.text('苹果影视'), findsOneWidget);
    expect(find.text('书音FM听书'), findsOneWidget);
    expect(find.text('看电影短剧'), findsNothing);

    // 再次点击 admin 收起
    await tester.tap(find.byKey(const ValueKey('plaza_author_group_100')));
    await tester.pumpAndSettle();
    expect(find.text('苹果影视'), findsNothing);
  });
}
