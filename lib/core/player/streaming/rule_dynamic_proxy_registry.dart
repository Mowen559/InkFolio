import 'dart:collection';
import 'dart:math';
import '../../../domain/models/rule.dart';

/// 单个规则注册的动态代理脚本条目
class RuleDynamicProxyEntry {
  final String token;
  final String ruleTitle;
  final HikerRule? rule;
  final String proxyJs;
  final int createdAtMs;

  const RuleDynamicProxyEntry({
    required this.token,
    required this.ruleTitle,
    this.rule,
    required this.proxyJs,
    required this.createdAtMs,
  });
}

/// 规则 `startProxyServer(proxyJS)` 动态代理脚本注册表（仅主 Isolate 持有）
///
/// 使用随机 128-bit hex token 隔离每条脚本并实施 LRU 容量上限（默认 16 条），
/// 同一规则注册相同脚本时自动复用 token，避免反复切集导致内存膨胀。
class RuleDynamicProxyRegistry {
  RuleDynamicProxyRegistry._();

  static final RuleDynamicProxyRegistry instance = RuleDynamicProxyRegistry._();
  static const int maxEntries = 16;
  static final Random _rng = Random.secure();

  final LinkedHashMap<String, RuleDynamicProxyEntry> _entries = LinkedHashMap();

  /// 生成 128-bit 随机 hex token
  static String _generateToken() {
    final buf = StringBuffer();
    for (var i = 0; i < 16; i++) {
      buf.write(_rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  /// 注册 `proxyJS` 并返回唯一 token；同规则同脚本自动复用并刷新 LRU 位置
  String register(
    String proxyJs, {
    String ruleTitle = '',
    HikerRule? rule,
  }) {
    final cleaned = proxyJs.trim();
    if (cleaned.isEmpty) return '';

    for (final existing in _entries.values) {
      if (existing.ruleTitle == ruleTitle && existing.proxyJs == cleaned) {
        final token = existing.token;
        _entries.remove(token);
        _entries[token] = RuleDynamicProxyEntry(
          token: token,
          ruleTitle: ruleTitle,
          rule: rule ?? existing.rule,
          proxyJs: cleaned,
          createdAtMs: DateTime.now().millisecondsSinceEpoch,
        );
        return token;
      }
    }

    while (_entries.length >= maxEntries) {
      _entries.remove(_entries.keys.first);
    }

    final token = _generateToken();
    _entries[token] = RuleDynamicProxyEntry(
      token: token,
      ruleTitle: ruleTitle,
      rule: rule,
      proxyJs: cleaned,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    return token;
  }

  /// 构造本地回环代理 URL
  static String buildUrl({required int port, required String token}) {
    final safePort = port > 0 ? port : 19896;
    if (token.isEmpty) return 'http://127.0.0.1:$safePort/proxy';
    return 'http://127.0.0.1:$safePort/proxy-js/$token';
  }

  /// 按 token 查找并刷新 LRU 位置
  RuleDynamicProxyEntry? lookup(String token) {
    final entry = _entries.remove(token);
    if (entry != null) _entries[token] = entry;
    return entry;
  }

  /// 按规则名称清理其注册的动态代理脚本
  void clearForRule(String ruleTitle) {
    _entries.removeWhere((_, entry) => entry.ruleTitle == ruleTitle);
  }

  /// 清空全部注册项（主要用于测试或重置）
  void clear() => _entries.clear();

  int get length => _entries.length;
}
