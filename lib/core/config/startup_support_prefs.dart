import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';

/// 启动开源支持与点亮仓库弹窗的轻量本地偏好存储（独立于 AppSettings 以避免单文件膨胀）
class StartupSupportPrefs {
  StartupSupportPrefs._();
  static final StartupSupportPrefs instance = StartupSupportPrefs._();

  static const String keyDismissedDate = '__startup_support_dismissed_date_v1__';
  static const String keyStarredRepos = '__startup_support_starred_repos_v1__';

  @visibleForTesting
  static Future<String?> Function(String key)? readerOverride;

  @visibleForTesting
  static Future<void> Function(String key, String value)? writerOverride;

  @visibleForTesting
  static DateTime Function()? nowOverride;

  final ValueNotifier<Set<String>> starredReposNotifier = ValueNotifier<Set<String>>(<String>{});

  String? _cachedDismissedDate;
  bool _loaded = false;

  static String formatLocalDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// 标准化 GitHub 仓库全称（对齐 deepcloud-ui 的 normalizeRepoName）
  static String normalizeRepoName(String repoOrUrl) {
    final trimmed = repoOrUrl.trim();
    final match = RegExp(r'github\.com/([^/]+/[^/]+)', caseSensitive: false).firstMatch(trimmed);
    final raw = match != null ? match.group(1)! : trimmed;
    return raw
        .replaceAll(RegExp(r'^/+|/+$'), '')
        .replaceAll(RegExp(r'\.git$', caseSensitive: false), '')
        .toLowerCase();
  }

  Future<String?> _read(String key) async {
    final ov = readerOverride;
    if (ov != null) return ov(key);
    if (!AppDatabase.instance.isDatabaseOpen) return null;
    try {
      return await AppDatabase.instance.getVar(key);
    } catch (_) {
      return null;
    }
  }

  Future<void> _write(String key, String value) async {
    final ov = writerOverride;
    if (ov != null) {
      await ov(key, value);
      return;
    }
    if (!AppDatabase.instance.isDatabaseOpen) return;
    try {
      await AppDatabase.instance.putVar(key, value);
    } catch (_) {}
  }

  Future<void> ensureLoaded({bool force = false}) async {
    if (_loaded && !force) return;
    final date = (await _read(keyDismissedDate))?.trim() ?? '';
    _cachedDismissedDate = date.isEmpty ? null : date;

    final rawStars = await _read(keyStarredRepos);
    final parsed = <String>{};
    if (rawStars != null && rawStars.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawStars);
        if (decoded is List) {
          for (final e in decoded) {
            final norm = normalizeRepoName(e.toString());
            if (norm.contains('/')) parsed.add(norm);
          }
        }
      } catch (_) {}
    }
    starredReposNotifier.value = Set<String>.unmodifiable(parsed);
    _loaded = true;
  }

  /// 当前本地自然日是否允许自动弹出支持弹窗
  Future<bool> shouldShowToday({DateTime? now}) async {
    await ensureLoaded();
    final today = formatLocalDate(now ?? (nowOverride?.call() ?? DateTime.now()));
    return _cachedDismissedDate != today;
  }

  /// 记录「今日不再提示」为当前本地自然日
  Future<void> dismissForToday({DateTime? now}) async {
    final today = formatLocalDate(now ?? (nowOverride?.call() ?? DateTime.now()));
    _cachedDismissedDate = today;
    _loaded = true;
    await _write(keyDismissedDate, today);
  }

  bool isRepoStarred(String repo) {
    final key = normalizeRepoName(repo);
    return starredReposNotifier.value.contains(key);
  }

  Future<void> markRepoStarred(String repo, {bool starred = true}) async {
    await ensureLoaded();
    final key = normalizeRepoName(repo);
    if (!key.contains('/')) return;
    final next = Set<String>.from(starredReposNotifier.value);
    final changed = starred ? next.add(key) : next.remove(key);
    if (!changed) return;
    starredReposNotifier.value = Set<String>.unmodifiable(next);
    await _write(keyStarredRepos, jsonEncode(next.toList()..sort()));
  }

  @visibleForTesting
  void resetForTesting() {
    _cachedDismissedDate = null;
    _loaded = false;
    starredReposNotifier.value = <String>{};
  }
}
