import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/router/action_dialog_helper.dart';
import 'package:deepcloud_mobile/core/router/action_models.dart';
import 'package:deepcloud_mobile/core/rules/comic_media_detector.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/text_layout_tile.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_image.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_select_dialog.dart';
import 'package:deepcloud_mobile/presentation/pages/reader/comic_image_view.dart';
import 'package:deepcloud_mobile/presentation/pages/reader/reader_offline_actions.dart';
import 'package:deepcloud_mobile/presentation/theme/app_theme.dart';

void main() {
  test('ComicMediaDetector identifies cartoon envelopes and pics lazyRules generically', () {
    final aggregatorRule = HikerRule(
      id: 'rule_agg',
      title: '多源合集',
      url: 'hiker://empty',
      type: 'all',
      colType: 'icon_round_small_4',
      findRule: '',
    );
    final root = RuleItem(
      title: '作品A',
      url: 'hiker://page/frameLoad?rule=多源合集',
    );
    final cartoonEnvelope = base64Encode(
      utf8.encode(jsonEncode({'title': '漫画站A', 'type': 'cartoon'})),
    );

    expect(
      ComicMediaDetector.isComicDetail(
        rule: aggregatorRule,
        rootItem: root,
        cleanTargetUrl: 'hiker://page/frameLoad?rule=多源合集',
        pageParams: {'RULE': cartoonEnvelope},
      ),
      isTrue,
    );

    expect(
      ComicMediaDetector.isComicDetail(
        rule: aggregatorRule,
        rootItem: root,
        cleanTargetUrl: 'https://example.com/item/1',
        episodes: const [
          {
            'title': '第1话',
            'url': "https://example.com/c1@lazyRule=.js:'pics://https://img.example/1.jpg'",
          },
        ],
      ),
      isTrue,
    );

    expect(
      ComicMediaDetector.isComicDetail(
        rule: aggregatorRule,
        rootItem: root,
        cleanTargetUrl: 'https://example.com/v/1',
        episodes: const [
          {'title': '第1集', 'url': 'https://example.com/v/1.m3u8#isVideo=true#'},
        ],
      ),
      isFalse,
    );
  });

  testWidgets('HikerSelectDialog renders extraButtonTitle and returns index -2', (tester) async {
    HikerSelectResult? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await HikerSelectDialog.show(
                  context,
                  title: '当前源',
                  options: const ['源A', '源B'],
                  extraButtonTitle: '动漫',
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('动漫'), findsOneWidget);
    await tester.tap(find.text('动漫'));
    await tester.pumpAndSettle();

    expect(result?.index, -2);
    expect(result?.title, '动漫');

    final cbScript = ActionDialogHelper.buildSelectCallbackScript(
      'return globalThis.__xpopupInvoke("xp_1", MY_INDEX, input);',
      result!,
    );
    expect(cbScript, contains('var MY_INDEX = -2;'));
  });

  testWidgets('TextLayoutTile.buildTextCenter displays non-actionable desc notice', (tester) async {
    final item = RuleItem(
      title: '解析失败：示例错误',
      desc: '可返回后重新进入，或切换其他接口',
      url: 'hiker://empty',
      colType: ArticleColType.textCenter1,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextLayoutTile.buildTextCenter(context, item, () {}),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('解析失败：示例错误'), findsOneWidget);
    expect(find.text('可返回后重新进入，或切换其他接口'), findsOneWidget);
  });

  testWidgets('ReaderOfflineActions.buildComicImage uses ComicImageView and HikerImage for headers', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderOfflineActions.buildComicImage(
            'https://img.example.com/p1.jpg@Referer=https://comic.example.com/',
            fit: BoxFit.fitWidth,
          ),
        ),
      ),
    );

    expect(find.byType(ComicImageView), findsOneWidget);
    expect(find.byType(HikerImage), findsOneWidget);
    final hikerImg = tester.widget<HikerImage>(find.byType(HikerImage));
    expect(
      hikerImg.imageUrl,
      'https://img.example.com/p1.jpg@Referer=https://comic.example.com/',
    );
  });
}
