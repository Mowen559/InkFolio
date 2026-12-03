import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/rules/hiker_draft_hot_reload_bus.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_draft_runner.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  group('HikerDraftHotReloadBus', () {
    test('推送草稿递增 revision 且保留最新内存快照', () {
      final bus = HikerDraftHotReloadBus.forTesting();
      var notifyCount = 0;
      bus.addListener(() => notifyCount += 1);

      final r1 = bus.publishDraft(
        rule: HikerRule(
          id: 'draft_1',
          title: '测试规则',
          url: 'https://example.invalid',
          colType: 'movie_3',
          findRule: 'js:\nsetResult([]);',
        ),
      );
      expect(r1, 1);
      expect(bus.latest?.rule.colType, 'movie_3');
      expect(bus.latest?.entry, HikerDraftEntry.home);

      final r2 = bus.publishDraft(
        rule: HikerRule(
          id: 'draft_1',
          title: '测试规则',
          url: 'https://example.invalid',
          colType: 'movie_1',
          findRule: 'js:\nsetResult([]);',
        ),
        entry: HikerDraftEntry.search,
        keyword: 'test',
        page: 2,
      );

      expect(r2, 2);
      expect(notifyCount, 2);
      expect(bus.latest?.revision, 2);
      expect(bus.latest?.rule.colType, 'movie_1');
      expect(bus.latest?.entry, HikerDraftEntry.search);
      expect(bus.latest?.keyword, 'test');
      expect(bus.latest?.page, 2);

      bus.clear();
      expect(bus.latest, isNull);
      expect(bus.revision, 0);
    });
  });
}
