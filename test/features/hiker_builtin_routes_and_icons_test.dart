import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/router/action_navigation_parser.dart';
import 'package:deepcloud_mobile/core/router/parser/hiker_action_models.dart';
import 'package:deepcloud_mobile/core/router/parser/navigation_action_parser.dart';
import 'package:deepcloud_mobile/presentation/components/image/hiker_builtin_icons.dart';

void main() {
  group('内置 hiker:// 路由与 hiker://images/ 图标映射测试', () {
    test('NavigationActionParser 与 ActionNavigationParser 均正确映射生态路由', () {
      expect(NavigationActionParser.parseNavigation('hiker://bookmark').kind, equals(HikerNavKind.collection));
      expect(NavigationActionParser.parseNavigation('hiker://history').kind, equals(HikerNavKind.collection));
      expect(NavigationActionParser.parseNavigation('hiker://explore').kind, equals(HikerNavKind.explore));
      expect(NavigationActionParser.parseNavigation('hiker://localMedia').kind, equals(HikerNavKind.localMedia));
      expect(NavigationActionParser.parseNavigation('hiker://js').kind, equals(HikerNavKind.jsPlugin));

      expect(ActionNavigationParser.parseNavigation('hiker://bookmark').kind, equals(HikerNavKind.collection));
      expect(ActionNavigationParser.parseNavigation('hiker://history').kind, equals(HikerNavKind.collection));
      expect(ActionNavigationParser.parseNavigation('hiker://explore').kind, equals(HikerNavKind.explore));
      expect(ActionNavigationParser.parseNavigation('hiker://localMedia').kind, equals(HikerNavKind.localMedia));
      expect(ActionNavigationParser.parseNavigation('hiker://js').kind, equals(HikerNavKind.jsPlugin));
    });

    testWidgets('HikerBuiltinIcons 映射 ic_star_fill 为矢量星标图标', (tester) async {
      final widget = HikerBuiltinIcons.tryBuild('hiker://images/ic_star_fill', width: 24, height: 24);
      expect(widget, isNotNull);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: widget)));
      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
      expect(HikerBuiltinIcons.tryBuild('hiker://images/null'), isNull);
    });
  });
}
