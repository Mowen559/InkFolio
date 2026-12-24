/// 单条更新日志条目
class ChangelogEntry {
  final String title;
  final String summary;

  const ChangelogEntry({required this.title, required this.summary});
}

/// 分类 / 单日更新小节（如 `新增` / `优化` / `修复` 或 `12-22`）
class ChangelogDay {
  final String dateLabel;
  final List<ChangelogEntry> entries;

  const ChangelogDay({required this.dateLabel, required this.entries});
}

/// 单个版本或单周更新大周期
class ChangelogWeek {
  final String weekLabel;
  final List<ChangelogDay> days;
  final bool isVersion;
  final String versionTag;
  final String dateHint;

  const ChangelogWeek({
    required this.weekLabel,
    required this.days,
    this.isVersion = false,
    this.versionTag = '',
    this.dateHint = '',
  });

  /// 选择器胶囊展示用的简短标签
  String get shortSelectorLabel => isVersion && versionTag.isNotEmpty ? versionTag : weekLabel;

  /// 总条目数
  int get totalEntries => days.fold<int>(0, (sum, d) => sum + d.entries.length);
}

/// 解析根目录 / 内置 `CHANGELOG.md`（同时兼容「按版本」与「按周-日」分层）
class ChangelogParser {
  ChangelogParser._();

  static const String assetPath = 'assets/CHANGELOG.md';
  static final RegExp _boldBullet = RegExp(r'^\*\*(.+?)\*\*[：:]\s*(.+)$');
  static final RegExp _versionHeader = RegExp(r'^v?(\d+\.\d+(?:\.\d+)?(?:[-+][\w.]+)?)(?:[（(]([^）)]+)[）)])?');

  static List<ChangelogWeek> parse(String markdown) {
    final sections = <ChangelogWeek>[];
    String? currentTitle;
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

    void flushSection() {
      flushDay();
      if (currentTitle != null && currentDays.isNotEmpty) {
        final raw = currentTitle!.trim();
        final verMatch = _versionHeader.firstMatch(raw);
        final isVer = verMatch != null && !raw.contains('第') && !raw.contains('周');
        sections.add(
          ChangelogWeek(
            weekLabel: raw,
            days: List<ChangelogDay>.unmodifiable(currentDays),
            isVersion: isVer,
            versionTag: isVer ? 'v${verMatch.group(1)}' : '',
            dateHint: isVer ? (verMatch.group(2)?.trim() ?? '') : '',
          ),
        );
      }
      currentTitle = null;
      currentDays = <ChangelogDay>[];
    }

    for (final rawLine in markdown.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.startsWith('## ')) {
        flushSection();
        currentTitle = line.substring(3).trim();
        continue;
      }
      if (line.startsWith('### ')) {
        flushDay();
        currentDayTitle = line.substring(4).trim();
        continue;
      }
      if (line.startsWith('- ') && currentTitle != null) {
        currentDayTitle ??= currentTitle;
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

    flushSection();
    return List<ChangelogWeek>.unmodifiable(sections);
  }
}
