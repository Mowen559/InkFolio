import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_atomic_and_cards.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_clean_poster_card.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_poster_template_runtime.dart';
import 'package:deepcloud_mobile/presentation/theme/app_theme.dart';
import 'package:deepcloud_mobile/presentation/theme/cover_ambient_palette.dart';

void main() {
  tearDown(CoverAmbientPalette.clearCache);

  group('L1/L2/L3 Dynamic Poster & Ambient Palette', () {
    testWidgets('DslCleanPosterCard supports L2 overrides, skeleton state, and tap actions', (tester) async {
      Map<String, dynamic>? tappedRecord;
      var isLoading = true;
      late StateSetter setHostState;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildDarkTheme(const Color(0xFF10B981), true, false),
          home: StatefulBuilder(
            builder: (context, setState) {
              setHostState = setState;
              final node = DeepNodeDefinition.fromJson({
                'id': 'card1',
                'type': 'MediaCard',
                'variant': 'clean-poster',
                'props': {
                  'aspectRatio': '3:4',
                  'radius': 20,
                  'badgeAnchor': 'topRight',
                  'motionPreset': 'none',
                  'loading': isLoading,
                },
                'onClick': [
                  {'type': 'navigate', 'page': 'detail'},
                ],
              });
              return Scaffold(
                body: SizedBox(
                  width: 180,
                  child: DslCleanPosterCard(
                    node: node,
                    props: node.props,
                    record: const {'title': '星际穿越', 'badge': '9.4'},
                    index: 0,
                    onTrigger: (_, {item, index, event}) => tappedRecord = item,
                  ),
                ),
              );
            },
          ),
        ),
      );
      await tester.pump();

      expect(find.text('星际穿越'), findsOneWidget);
      expect(find.text('9.4'), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w.runtimeType.toString().contains('Skeleton')),
        findsWidgets,
      );

      final aspect = tester.widget<AspectRatio>(find.byType(AspectRatio).first);
      expect(aspect.aspectRatio, closeTo(0.75, 0.001));

      setHostState(() => isLoading = false);
      await tester.pump();

      await tester.tap(find.text('星际穿越'));
      await tester.pump();
      expect(tappedRecord?['title'], '星际穿越');
    });

    testWidgets('L3 custom poster template validates primitives, binds item fields, and triggers click', (tester) async {
      Map<String, dynamic>? triggeredItem;
      final node = DeepNodeDefinition.fromJson({
        'id': 'custom_card',
        'type': 'MediaCard',
        'variant': 'custom-poster',
        'props': {
          'motionPreset': 'none',
          'template': {
            'id': 'root_col',
            'type': 'Column',
            'children': [
              {
                'id': 'poster_stack',
                'type': 'Stack',
                'props': {'ratio': '2:3'},
                'children': [
                  {
                    'id': 'img',
                    'type': 'Image',
                    'props': {'src': r'${item.cover}'},
                  },
                  {
                    'id': 'tag',
                    'type': 'Badge',
                    'props': {'text': r'${item.score}'},
                    'style': {'anchor': 'topRight'},
                  },
                ],
              },
              {
                'id': 'box_meta',
                'type': 'Box',
                'children': [
                  {
                    'id': 'title_txt',
                    'type': 'Text',
                    'props': {'text': r'${item.title}', 'weight': 'bold'},
                  },
                ],
              },
            ],
          },
        },
        'onClick': [
          {'type': 'openDetail'},
        ],
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SizedBox(
              width: 200,
              child: Builder(
                builder: (context) => DslAtomicAndCards.buildAtomicOrCard(
                  context: context,
                  node: node,
                  props: node.props,
                  boundData: null,
                  variant: 'custom-poster',
                  item: const {
                    'title': '沙丘 2',
                    'score': 'IMAX',
                    'cover': '',
                  },
                  index: 2,
                  onTrigger: (_, {item, index, event}) => triggeredItem = item,
                  buildChild: (_, {item, index, siblingItems}) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('沙丘 2'), findsOneWidget);
      expect(find.text('IMAX'), findsOneWidget);
      expect(find.byType(DslCleanPosterCard), findsNothing);

      await tester.tap(find.text('沙丘 2'));
      await tester.pump();
      expect(triggeredItem?['title'], '沙丘 2');
    });

    testWidgets('L3 invalid or overly deep template falls back safely to DslCleanPosterCard', (tester) async {
      final invalidNode = DeepNodeDefinition.fromJson({
        'id': 'bad_card',
        'type': 'MediaCard',
        'variant': 'custom-poster',
        'props': {
          'motionPreset': 'none',
          'template': {
            'id': 'bad_root',
            'type': 'WebSurface', // 不在允许的原子白名单内
          },
        },
      });

      expect(
        DslPosterTemplateRuntime.isValidTemplate(
          DeepNodeDefinition.fromJson({'id': 'bad', 'type': 'WebSurface'}),
        ),
        isFalse,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SizedBox(
              width: 180,
              child: Builder(
                builder: (ctx) => DslPosterTemplateRuntime.buildCustomPoster(
                  context: ctx,
                  node: invalidNode,
                  props: invalidNode.props,
                  record: const {'title': '安全回退片名'},
                  index: 0,
                  onTrigger: (_, {item, index, event}) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(DslCleanPosterCard), findsOneWidget);
      expect(find.text('安全回退片名'), findsOneWidget);
    });

    testWidgets('CoverAmbientGlow picks seeded cover accent color and transitions cleanly', (tester) async {
      CoverAmbientPalette.seedForTest(
        'https://example.com/poster.jpg',
        Brightness.dark,
        const Color(0xFFF59E0B),
      );

      var url = 'https://example.com/poster.jpg';
      late StateSetter setHostState;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: StatefulBuilder(
            builder: (context, setState) {
              setHostState = setState;
              return Scaffold(
                body: SizedBox(
                  width: 300,
                  height: 200,
                  child: CoverAmbientGlow(imageUrl: url),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final box = tester.widget<AnimatedContainer>(find.byType(AnimatedContainer));
      final grad = (box.decoration as BoxDecoration).gradient as RadialGradient;
      expect(grad.colors.first.value & 0x00FFFFFF, const Color(0xFFF59E0B).value & 0x00FFFFFF);

      CoverAmbientPalette.seedForTest(
        'https://example.com/poster2.jpg',
        Brightness.dark,
        const Color(0xFFEC4899),
      );
      setHostState(() => url = 'https://example.com/poster2.jpg');
      await tester.pumpAndSettle();

      final box2 = tester.widget<AnimatedContainer>(find.byType(AnimatedContainer));
      final grad2 = (box2.decoration as BoxDecoration).gradient as RadialGradient;
      expect(grad2.colors.first.value & 0x00FFFFFF, const Color(0xFFEC4899).value & 0x00FFFFFF);
    });
  });
}
