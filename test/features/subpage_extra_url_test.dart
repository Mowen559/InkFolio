import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/router/hiker_action.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  group('Subpage extra.url -> MY_URL parity', () {
    test('uses item.extra.url when hiker://page/ has no ?url= query param', () {
      final item = RuleItem(
        title: 'Demo',
        url: 'hiker://page/ep',
        colType: ArticleColType.movie3,
        extra: {
          'url': 'https://api.example.test/detail?series_id=7710503618658454553',
          'pageTitle': 'Demo',
        },
      );
      expect(
        HikerActionDispatcher.resolveSubpageExecutionUrl('hiker://page/ep', item),
        equals('https://api.example.test/detail?series_id=7710503618658454553'),
      );
    });

    test('prefers query ?url= or ?realurl= over item.extra.url', () {
      final item = RuleItem(
        title: 'Demo',
        url: 'hiker://page/ep?url=https%3A%2F%2Fquery.example%2F1',
        colType: ArticleColType.movie3,
        extra: {
          'url': 'https://api.example.test/detail?series_id=999',
        },
      );
      expect(
        HikerActionDispatcher.resolveSubpageExecutionUrl(
          'hiker://page/ep?url=https%3A%2F%2Fquery.example%2F1',
          item,
        ),
        equals('https://query.example/1'),
      );
      expect(
        HikerActionDispatcher.resolveSubpageExecutionUrl(
          'hiker://page/ep#noHistory#?realurl=https%3A%2F%2Freal.example%2F2',
          item,
        ),
        equals('https://real.example/2'),
      );
    });

    test('falls back to original targetUrl when neither query nor extra.url provides valid url', () {
      final item = RuleItem(
        title: 'Demo',
        url: 'hiker://page/ep',
        colType: ArticleColType.movie3,
        extra: {'url': 'hiker://empty'},
      );
      expect(
        HikerActionDispatcher.resolveSubpageExecutionUrl('hiker://page/ep', item),
        equals('hiker://page/ep'),
      );
      expect(
        HikerActionDispatcher.resolveSubpageExecutionUrl('https://plain.example/list', item),
        equals('https://plain.example/list'),
      );
    });
  });
}
