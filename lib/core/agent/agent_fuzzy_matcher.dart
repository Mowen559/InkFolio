/// 剧集指令归一化结果
class NormalizedEpisodeQuery {
  final int? oneBasedIndex;
  final int relativeOffset; // +1 下一集, -1 上一集
  final bool isLatestOrLast;
  final String raw;

  const NormalizedEpisodeQuery({
    this.oneBasedIndex,
    this.relativeOffset = 0,
    this.isLatestOrLast = false,
    required this.raw,
  });
}

/// 动态白盒模糊匹配与中文剧集编号归一化工具（严禁预置任何硬编码规则）
class AgentFuzzyMatcher {
  static const Map<String, int> _cnDigits = {
    '零': 0,
    '〇': 0,
    '一': 1,
    '壹': 1,
    '二': 2,
    '两': 2,
    '贰': 2,
    '三': 3,
    '叁': 3,
    '四': 4,
    '肆': 4,
    '五': 5,
    '伍': 5,
    '六': 6,
    '陆': 6,
    '七': 7,
    '柒': 7,
    '八': 8,
    '捌': 8,
    '九': 9,
    '玖': 9,
  };

  /// 解析中文或阿拉伯数字集数，以及“下一集 / 上一集 / 大结局 / latest”
  static NormalizedEpisodeQuery normalizeEpisode(String raw) {
    final text = raw.trim();
    final lower = text.toLowerCase();
    if (lower == 'next' || text.contains('下一集') || text.contains('下一章') || text.contains('下集')) {
      return NormalizedEpisodeQuery(relativeOffset: 1, raw: raw);
    }
    if (lower == 'prev' || lower == 'previous' || text.contains('上一集') || text.contains('上一章') || text.contains('上集')) {
      return NormalizedEpisodeQuery(relativeOffset: -1, raw: raw);
    }
    if (lower == 'latest' || lower == 'last' || text.contains('大结局') || text.contains('最新') || text.contains('最后一集')) {
      return NormalizedEpisodeQuery(isLatestOrLast: true, raw: raw);
    }

    final digitMatch = RegExp(r'(\d+)').firstMatch(text);
    if (digitMatch != null) {
      final numVal = int.tryParse(digitMatch.group(1)!);
      if (numVal != null && numVal > 0) {
        return NormalizedEpisodeQuery(oneBasedIndex: numVal, raw: raw);
      }
    }

    final cleaned = text.replaceAll(RegExp(r'[第集话章回期\s]'), '');
    final cnVal = parseChineseNumber(cleaned);
    if (cnVal != null && cnVal > 0) {
      return NormalizedEpisodeQuery(oneBasedIndex: cnVal, raw: raw);
    }
    return NormalizedEpisodeQuery(raw: raw);
  }

  /// 将简单中文数字（1~9999）转换为整数
  static int? parseChineseNumber(String text) {
    if (text.isEmpty) return null;
    int total = 0;
    int current = 0;
    bool hasToken = false;

    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      if (_cnDigits.containsKey(ch)) {
        current = _cnDigits[ch]!;
        hasToken = true;
      } else if (ch == '十' || ch == '拾') {
        total += (current == 0 ? 1 : current) * 10;
        current = 0;
        hasToken = true;
      } else if (ch == '百' || ch == '佰') {
        total += (current == 0 ? 1 : current) * 100;
        current = 0;
        hasToken = true;
      } else if (ch == '千' || ch == '仟') {
        total += (current == 0 ? 1 : current) * 1000;
        current = 0;
        hasToken = true;
      } else {
        return null;
      }
    }
    return hasToken ? total + current : null;
  }

  /// 对动态候选集合评分（精确 > 前缀 > 子串 > 词元包含）
  static List<ScoredCandidate<T>> rankCandidates<T>({
    required List<T> items,
    required String query,
    required String Function(T item) titleOf,
  }) {
    final normQuery = _normalizeText(query);
    if (normQuery.isEmpty) return [];

    final scored = <ScoredCandidate<T>>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final title = _normalizeText(titleOf(item));
      if (title.isEmpty) continue;

      int score = 0;
      if (title == normQuery) {
        score = 100;
      } else if (title.startsWith(normQuery)) {
        score = 85;
      } else if (title.contains(normQuery)) {
        score = 70;
      } else if (normQuery.contains(title)) {
        score = 60;
      } else {
        final overlap = _charOverlapScore(normQuery, title);
        if (overlap >= 0.6) score = (overlap * 55).round();
      }

      if (score > 0) {
        // 列表靠前者（如最近使用/最新足迹）在同分时获得轻微顺位加权
        scored.add(ScoredCandidate(item: item, score: score, orderIndex: i));
      }
    }

    scored.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore != 0 ? byScore : a.orderIndex.compareTo(b.orderIndex);
    });
    return scored;
  }

  /// 判定匹配结果是否构成歧义：高分多候选返回 true
  static bool isAmbiguous<T>(List<ScoredCandidate<T>> ranked) {
    if (ranked.length < 2) return false;
    final top = ranked.first.score;
    final second = ranked[1].score;
    if (top == 100 && second < 100) return false;
    return (top - second) <= 15 && second >= 60;
  }

  static String _normalizeText(String input) {
    return input
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll(RegExp(r'[\s·\-_:：“”"()（）【】\[\]]+'), '')
        .toLowerCase();
  }

  static double _charOverlapScore(String a, String b) {
    final setA = a.runes.toSet();
    final setB = b.runes.toSet();
    if (setA.isEmpty || setB.isEmpty) return 0;
    final common = setA.intersection(setB).length;
    return common / setA.length;
  }
}

class ScoredCandidate<T> {
  final T item;
  final int score;
  final int orderIndex;

  const ScoredCandidate({
    required this.item,
    required this.score,
    required this.orderIndex,
  });
}
