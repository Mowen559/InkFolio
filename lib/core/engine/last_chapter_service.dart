import 'dart:convert';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import 'hiker_isolate_runner.dart';

/// 海阔视界收藏追更服务 (对齐原生 last_chapter_rule 与 setLastChapterRule)
class LastChapterService {
  LastChapterService._();
  static final LastChapterService instance = LastChapterService._();

  /// 读取规则声明的 last_chapter_rule（支持 source_json 与运行时动态覆写）
  Future<String?> resolveLastChapterRule(HikerRule rule) async {
    final override = await AppDatabase.instance.getVar('${rule.title}@__last_chapter_rule__');
    if (override != null && override.trim().isNotEmpty) {
      return override.trim();
    }
    if (rule.sourceJson != null && rule.sourceJson!.trim().isNotEmpty) {
      try {
        final map = jsonDecode(rule.sourceJson!);
        if (map is Map) {
          final raw = (map['last_chapter_rule'] ?? map['lastChapterRule'])?.toString().trim();
          if (raw != null && raw.isNotEmpty) return raw;
        }
      } catch (_) {}
    }
    return null;
  }

  /// 执行最新章节检查，返回最新章节/更新提示文本（失败或无规则返回 null）
  Future<String?> checkLatestChapter({
    required HikerRule rule,
    required String targetUrl,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final chapterRule = await resolveLastChapterRule(rule);
    if (chapterRule == null || chapterRule.isEmpty) return null;

    final engine = HikerIsolateRunner(rule: rule, timeout: timeout);
    try {
      await engine.initSandbox(
        currentUrl: targetUrl,
        input: targetUrl,
        myType: 'detail',
      );
      final code = chapterRule.startsWith('js:')
          ? chapterRule
          : 'js:var __res = pdfh(request(MY_URL), ${jsonEncode(chapterRule)}); setResult([{title: __res, url: "hiker://empty"}]);';
      final items = await engine.executeCode(code);
      if (items.isEmpty) return null;
      final latest = items.first.title.trim();
      if (latest.isEmpty || latest == 'hiker://empty') return null;
      await AppDatabase.instance.putVar(
        '${rule.title}@__latest_chapter__|$targetUrl',
        latest,
      );
      return latest;
    } catch (_) {
      return null;
    } finally {
      engine.dispose();
    }
  }
}
