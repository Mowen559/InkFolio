import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_poster_marquee.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_season_episode_picker.dart';

void main() {
  final fixture = jsonDecode(
    File('../packages/deep-page-dsl/__tests__/fixtures/media-experience-ui-kit.dcapp.json')
        .readAsStringSync(),
  ) as Map<String, dynamic>;
  final pkg = DeepAppPackage.fromJson(fixture);

  testWidgets('五种页面都能在 390×844 视口通过 Flutter DSL 渲染', (tester) async {
    final changedForms = <String, dynamic>{};
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    for (final pageKey in [
      'home',
      'search',
      'detail',
      'library',
      'preferences'
    ]) {
      final page = Map<String, dynamic>.from(fixture['pages'][pageKey] as Map);
      final root = DeepNodeDefinition.fromJson(
          Map<String, dynamic>.from(page['root'] as Map));
      await tester.pumpWidget(MaterialApp(
        home: TickerMode(
          enabled: false,
          child: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: DeepPageRenderer(
                pkg: pkg,
                root: root,
                state: Map<String, dynamic>.from(page['state'] as Map? ?? {}),
                onFormChanged: (field, value) => changedForms[field] = value,
                hasMore: false,
                onTriggerActions: (_, {item, index, event}) {},
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull,
          reason: '$pageKey page failed to render');
      if (pageKey == 'preferences') {
        await tester.tap(find.byType(Switch));
        await tester.pump();
        expect(changedForms['reduce-motion'], isTrue);
      }
    }
  });

  testWidgets('发现和详情页面实际路由到新增 Flutter 节点组件', (tester) async {
    final home = Map<String, dynamic>.from(fixture['pages']['home'] as Map);
    await tester.pumpWidget(MaterialApp(
      home: TickerMode(
        enabled: false,
        child: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: DeepPageRenderer(
              pkg: pkg,
              root: DeepNodeDefinition.fromJson(
                  Map<String, dynamic>.from(home['root'] as Map)),
              state: Map<String, dynamic>.from(home['state'] as Map),
              onTriggerActions: (_, {item, index, event}) {},
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(DslPosterMarquee), findsOneWidget);

    final detail = Map<String, dynamic>.from(fixture['pages']['detail'] as Map);
    await tester.pumpWidget(MaterialApp(
      home: TickerMode(
        enabled: false,
        child: Scaffold(
          body: DeepPageRenderer(
            pkg: pkg,
            root: DeepNodeDefinition.fromJson(
                Map<String, dynamic>.from(detail['root'] as Map)),
            state: Map<String, dynamic>.from(detail['state'] as Map),
            onTriggerActions: (_, {item, index, event}) {},
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(DslSeasonEpisodePicker), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
