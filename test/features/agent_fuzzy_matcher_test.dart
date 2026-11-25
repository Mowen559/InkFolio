import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_fuzzy_matcher.dart';

void main() {
  group('AgentFuzzyMatcher', () {
    test('normalizes Chinese numbers, digits, relative offsets, and latest', () {
      expect(AgentFuzzyMatcher.normalizeEpisode('第五集').oneBasedIndex, 5);
      expect(AgentFuzzyMatcher.normalizeEpisode('第十二集').oneBasedIndex, 12);
      expect(AgentFuzzyMatcher.normalizeEpisode('第08集').oneBasedIndex, 8);
      expect(AgentFuzzyMatcher.normalizeEpisode('25').oneBasedIndex, 25);
      expect(AgentFuzzyMatcher.normalizeEpisode('下一集').relativeOffset, 1);
      expect(AgentFuzzyMatcher.normalizeEpisode('next').relativeOffset, 1);
      expect(AgentFuzzyMatcher.normalizeEpisode('上一章').relativeOffset, -1);
      expect(AgentFuzzyMatcher.normalizeEpisode('大结局').isLatestOrLast, isTrue);
      expect(AgentFuzzyMatcher.normalizeEpisode('latest').isLatestOrLast, isTrue);
    });

    test('ranks exact/prefix matches above substring and detects ambiguity', () {
      final rules = ['云盘君.简', '云盘君Pro', '枫叶影院', '星辰影视'];

      final exact = AgentFuzzyMatcher.rankCandidates(
        items: rules,
        query: '枫叶影院',
        titleOf: (s) => s,
      );
      expect(exact.first.item, '枫叶影院');
      expect(exact.first.score, 100);
      expect(AgentFuzzyMatcher.isAmbiguous(exact), isFalse);

      final ambiguous = AgentFuzzyMatcher.rankCandidates(
        items: rules,
        query: '云盘君',
        titleOf: (s) => s,
      );
      expect(ambiguous.length, 2);
      expect(AgentFuzzyMatcher.isAmbiguous(ambiguous), isTrue);
    });
  });
}
