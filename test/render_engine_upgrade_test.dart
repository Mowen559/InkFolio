import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_rich_text.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔移动端渲染引擎升级规范与复合尺寸解析测试 (Stage 14)', () {
    test('1. ArticleColType.fromString 应当剥离行内复合尺寸参数并精准命中基础类型', () {
      expect(ArticleColType.fromString('movie_3{height: 120}'), ArticleColType.movie3);
      expect(ArticleColType.fromString('movie_3{0.5}'), ArticleColType.movie3);
      expect(ArticleColType.fromString('pic_1{16:9}'), ArticleColType.pic1);
      expect(ArticleColType.fromString('movie_1_vertical_pic_blur'), ArticleColType.movie1VerticalPicBlur);
      expect(ArticleColType.fromString('text_1{height: 40}'), ArticleColType.text1);
      expect(ArticleColType.fromString(null), ArticleColType.movie3);
    });

    test('2. RuleItem.fromJson 应当提取 customHeight, customAspectRatio 与 isBlur 标记', () {
      // 复合高度解析
      final itemHeight = RuleItem.fromJson({
        'title': '测试海报1',
        'col_type': 'movie_3{height: 180}',
      });
      expect(itemHeight.colType, ArticleColType.movie3);
      expect(itemHeight.customHeight, 180.0);
      expect(itemHeight.customAspectRatio, isNull);
      expect(itemHeight.isBlur, isFalse);

      // 复合宽高比解析 ({w:h})
      final itemRatioColon = RuleItem.fromJson({
        'title': '测试横幅',
        'col_type': 'pic_1{16:9}',
      });
      expect(itemRatioColon.colType, ArticleColType.pic1);
      expect(itemRatioColon.customAspectRatio, closeTo(16 / 9, 0.001));

      // 复合单值比例解析 ({0.75})
      final itemRatioSingle = RuleItem.fromJson({
        'title': '测试方图',
        'col_type': 'pic_3{0.75}',
      });
      expect(itemRatioSingle.colType, ArticleColType.pic3);
      expect(itemRatioSingle.customAspectRatio, 0.75);

      // 高斯模糊标记解析
      final itemBlur = RuleItem.fromJson({
        'title': '影视大片',
        'col_type': 'movie_1_vertical_pic_blur',
      });
      expect(itemBlur.colType, ArticleColType.movie1VerticalPicBlur);
      expect(itemBlur.isBlur, isTrue);

      // 从 extra 字段读取
      final itemFromExtra = RuleItem.fromJson({
        'title': '外部覆盖条目',
        'col_type': 'movie_3',
        'extra': {
          'height': 220,
          'aspectRatio': 1.2,
          'isBlur': true,
        },
      });
      expect(itemFromExtra.customHeight, 220.0);
      expect(itemFromExtra.customAspectRatio, 1.2);
      expect(itemFromExtra.isBlur, isTrue);
    });

    test('3. HikerRichText 胶囊徽章 (Badge) 与行内样式解析', () {
      final richSpan = HikerRichText.parseSpans(
        '<span style="background-color: #ff5722; color: #ffffff;">4K超清</span> 电影大片',
        const TextStyle(fontSize: 14),
      );

      expect(richSpan, isA<TextSpan>());
      final textSpan = richSpan as TextSpan;
      expect(textSpan.children, isNotNull);
      expect(textSpan.children!.length, greaterThanOrEqualTo(2));

      // 第一个 span 应当是 WidgetSpan (胶囊 Badge)
      expect(textSpan.children!.first, isA<WidgetSpan>());
    });

    testWidgets('4. ColTypeResolver 构建复合尺寸与模糊卡片渲染测试', (tester) async {
      final itemBlur = RuleItem.fromJson({
        'title': '奥本海默 (4K IMAX)',
        'desc': '9.1分 · 诺兰执导传记历史巨作',
        'pic': 'https://images.unsplash.com/photo-1446776811953-b23d57bd21aa',
        'col_type': 'movie_1_vertical_pic_blur',
      });

      final itemCustomHeight = RuleItem.fromJson({
        'title': '流浪地球 2',
        'desc': '9.3分 · 50岁以上出列',
        'pic': 'https://images.unsplash.com/photo-1451187580459-43490279c0fa',
        'col_type': 'movie_3{height: 160}',
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return SingleChildScrollView(
                  child: Column(
                    children: [
                      ColTypeResolver.buildItemWidget(
                        context: context,
                        item: itemBlur,
                        onTap: () {},
                      ),
                      ColTypeResolver.buildItemWidget(
                        context: context,
                        item: itemCustomHeight,
                        onTap: () {},
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );

      await tester.pump();

      // 验证文本成功渲染且未抛出任何布局溢出错误
      expect(find.text('奥本海默 (4K IMAX)'), findsOneWidget);
      expect(find.text('流浪地球 2'), findsOneWidget);
    });
  });
}
