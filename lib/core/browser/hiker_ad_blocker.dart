import 'dart:convert';
import '../database/app_database.dart';

/// 轻量可配置 WebView 广告与追踪 URL 拦截器
/// 严格遵守零内置商业规则红线：仅提供技术拦截引擎与用户自定义规则持久化，不预置第三方商业黑名单。
class HikerAdBlocker {
  HikerAdBlocker._();
  static final HikerAdBlocker instance = HikerAdBlocker._();

  static const String _storageKey = '__system_adblock_rules__';
  bool _loaded = false;
  bool enabled = true;
  final List<String> _rawRules = [];
  final List<RegExp> _compiledRegexes = [];
  final Set<String> _blockedHosts = {};

  List<String> get rules => List.unmodifiable(_rawRules);

  bool get hasActiveRules =>
      enabled && (_blockedHosts.isNotEmpty || _compiledRegexes.isNotEmpty);

  /// 从本地 SQLite 异步加载用户配置的拦截规则
  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await AppDatabase.instance.getVar(_storageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _applyRules(decoded.map((e) => e.toString()).toList());
        }
      }
    } catch (_) {}
  }

  /// 更新并持久化用户自定义广告拦截规则（支持域名、`||domain^` 简写与 `/regex/`）
  Future<void> setRules(List<String> nextRules, {bool persist = true}) async {
    _loaded = true;
    _applyRules(nextRules);
    if (persist) {
      try {
        await AppDatabase.instance.putVar(_storageKey, jsonEncode(_rawRules));
      } catch (_) {}
    }
  }

  /// 添加单条拦截规则
  Future<void> addRule(String rule, {bool persist = true}) async {
    final trimmed = rule.trim();
    if (trimmed.isEmpty || _rawRules.contains(trimmed)) return;
    await setRules([..._rawRules, trimmed], persist: persist);
  }

  /// 判断目标请求 URL 是否命中用户配置的广告拦截规则
  bool shouldBlock(String url) {
    if (!enabled || (_blockedHosts.isEmpty && _compiledRegexes.isEmpty)) {
      return false;
    }
    final uri = Uri.tryParse(url);
    final host = uri?.host.toLowerCase() ?? '';
    if (host.isNotEmpty) {
      for (final blocked in _blockedHosts) {
        if (host == blocked || host.endsWith('.$blocked')) return true;
      }
    }
    for (final re in _compiledRegexes) {
      if (re.hasMatch(url)) return true;
    }
    return false;
  }

  void _applyRules(List<String> entries) {
    _rawRules.clear();
    _blockedHosts.clear();
    _compiledRegexes.clear();

    for (final item in entries) {
      final line = item.trim();
      if (line.isEmpty || line.startsWith('!') || line.startsWith('#')) continue;
      _rawRules.add(line);

      if (line.startsWith('||') && line.endsWith('^')) {
        final domain = line.substring(2, line.length - 1).trim().toLowerCase();
        if (domain.isNotEmpty) _blockedHosts.add(domain);
        continue;
      }
      final regexMatch = RegExp(r'^/(.+)/([a-zA-Z]*)$').firstMatch(line);
      if (regexMatch != null) {
        try {
          _compiledRegexes.add(
            RegExp(regexMatch.group(1)!, caseSensitive: false),
          );
        } catch (_) {}
        continue;
      }
      if (!line.contains('/') && !line.contains('*') && line.contains('.')) {
        _blockedHosts.add(line.toLowerCase());
      } else {
        try {
          final escaped = RegExp.escape(line).replaceAll(r'\*', '.*');
          _compiledRegexes.add(RegExp(escaped, caseSensitive: false));
        } catch (_) {}
      }
    }
  }
}
