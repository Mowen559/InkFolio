/// 单条更新日志条目
class ChangelogEntry {
  final String title;
  final String summary;

  const ChangelogEntry({required this.title, required this.summary});
}

/// 单日更新小周期
class ChangelogDay {
  final String dateLabel;
  final List<ChangelogEntry> entries;

  const ChangelogDay({required this.dateLabel, required this.entries});
}

/// 单周更新大周期
class ChangelogWeek {
  final String weekLabel;
  final List<ChangelogDay> days;

  const ChangelogWeek({required this.weekLabel, required this.days});
}

/// 解析根目录 / 内置 `CHANGELOG.md` 的周-日分层解析器
class ChangelogParser {
  ChangelogParser._();

  static const String assetPath = 'assets/CHANGELOG.md';
  static final RegExp _boldBullet = RegExp(r'^\*\*(.+?)\*\*[：:]\s*(.+)$');

  static List<ChangelogWeek> parse(String markdown) {
    final weeks = <ChangelogWeek>[];
    String? currentWeekTitle;
    var currentDays = <ChangelogDay>[];
    String? currentDayTitle;
    var currentEntries = <ChangelogEntry>[];

    void flushDay() {
      if (currentDayTitle != null && currentEntries.isNotEmpty) {
        currentDays.add(
          ChangelogDay(
            dateLabel: currentDayTitle!,
            entries: List<ChangelogEntry>.unmodifiable(currentEntries),
          ),
        );
      }
      currentDayTitle = null;
      currentEntries = <ChangelogEntry>[];
    }

    void flushWeek() {
      flushDay();
      if (currentWeekTitle != null && currentDays.isNotEmpty) {
        weeks.add(
          ChangelogWeek(
            weekLabel: currentWeekTitle!,
            days: List<ChangelogDay>.unmodifiable(currentDays),
          ),
        );
      }
      currentWeekTitle = null;
      currentDays = <ChangelogDay>[];
    }

    for (final rawLine in markdown.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.startsWith('## ')) {
        flushWeek();
        currentWeekTitle = line.substring(3).trim();
        continue;
      }
      if (line.startsWith('### ')) {
        flushDay();
        currentDayTitle = line.substring(4).trim();
        continue;
      }
      if (line.startsWith('- ') && currentWeekTitle != null) {
        currentDayTitle ??= currentWeekTitle;
        final body = line.substring(2).trim();
        if (body.isEmpty) continue;
        final match = _boldBullet.firstMatch(body);
        if (match != null) {
          currentEntries.add(
            ChangelogEntry(
              title: match.group(1)!.trim(),
              summary: match.group(2)!.trim(),
            ),
          );
        } else {
          currentEntries.add(ChangelogEntry(title: '', summary: body));
        }
      }
    }

    flushWeek();
    return List<ChangelogWeek>.unmodifiable(weeks);
  }
}
