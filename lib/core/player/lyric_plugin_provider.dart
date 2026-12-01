import 'dart:io';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../kernel/contribution_registry.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../engine/hiker_isolate_runner.dart';
import '../network/http_client.dart';

/// 歌词插件匹配结果
class LyricMatchResult {
  final String content;
  final String sourceLabel;

  const LyricMatchResult({
    required this.content,
    required this.sourceLabel,
  });
}

/// 通用歌词插件调度中枢 (LyricPluginProvider)
///
/// 遵循规范 6.3 与铁律四（中立测试器定位）：
/// 1. 动态探测本地已安装的歌词规则（如《歌词适配》、《音乐歌词》等），杜绝硬编码业务代码；
/// 2. 解耦式 Provider Pipeline：通过标准沙箱隔离执行规则搜索或跨规则提取；
/// 3. 脱机自治与静默容错：沙箱报错或超时（4s）自动优雅降级，绝不影响音频正常播放。
class LyricPluginProvider {
  static final LyricPluginProvider instance = LyricPluginProvider._();
  LyricPluginProvider._();

  /// 查找本地已安装的歌词插件规则 (优先匹配含"歌词"或"适配"的规则)
  Future<HikerRule?> findInstalledLyricRule() async {
    try {
      final rules = await AppDatabase.instance.getAllRules();
      for (final r in rules) {
        final t = r.title.toLowerCase();
        if (t.contains('歌词适配') || t.contains('歌词') || t.contains('lrc')) {
          return r;
        }
      }
    } catch (_) {}
    return null;
  }

  /// 依据歌曲标题与歌手名，通过本地歌词插件检索 LRC 歌词
  Future<LyricMatchResult?> matchLyric({
    required String title,
    String artist = '',
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty || cleanTitle == '未知音频') return null;

    final contributed = ContributionRegistry.instance.providers.listByRole('lyrics-provider');
    for (final p in contributed) {
      if (p.customInvoker == null) continue;
      try {
        final raw = await p.customInvoker!({
          'title': cleanTitle,
          'artist': artist,
        }).timeout(const Duration(seconds: 4));
        if (raw is LyricMatchResult && raw.content.isNotEmpty) return raw;
        if (raw is String && _isLrcText(raw)) {
          return LyricMatchResult(content: raw, sourceLabel: p.description.isNotEmpty ? p.description : p.providerId);
        }
      } catch (_) {}
    }

    final rule = await findInstalledLyricRule();
    if (rule == null) return null;

    try {
      final query = artist.isNotEmpty && artist != '未知歌手'
          ? '$cleanTitle $artist'
          : cleanTitle;

      // 通过 Isolate 隔离沙箱调度歌词规则执行搜索
      final items = await HikerIsolateRunner.execute(
        rule: rule,
        currentUrl: rule.url,
        keyword: query,
        myType: 'search',
        timeout: const Duration(seconds: 4),
      );

      if (items.isEmpty) return null;

      // 从返回条目中提取歌词内容或歌词直链
      return await _extractLyricFromItems(items, rule.title);
    } catch (e) {
      debugPrint('[LyricPluginProvider] 规则 ${rule.title} 匹配异常 (静默降级): $e');
      return null;
    }
  }

  /// 从规则返回的条目列表中提取有效 LRC 歌词
  Future<LyricMatchResult?> _extractLyricFromItems(
    List<RuleItem> items,
    String ruleTitle,
  ) async {
    for (final item in items) {
      // 1. 检查条目自身 extra 是否直接内联了 LRC 文本
      final extraLrc = item.extra['lyric']?.toString() ?? item.extra['lrc']?.toString();
      if (extraLrc != null && _isLrcText(extraLrc)) {
        return LyricMatchResult(
          content: extraLrc,
          sourceLabel: '$ruleTitle 适配',
        );
      }

      // 2. 检查 desc 字段是否直接包含了歌词正文
      final descStr = item.desc ?? '';
      if (_isLrcText(descStr)) {
        return LyricMatchResult(
          content: descStr,
          sourceLabel: '$ruleTitle 适配',
        );
      }

      // 3. 检查 URL 是否为在线 LRC 文本直链
      final url = (item.url ?? '').trim();
      if (url.startsWith('http://') || url.startsWith('https://')) {
        if (url.toLowerCase().contains('.lrc') || url.contains('lyric') || url.contains('lrc=')) {
          final fetched = await _fetchRemoteLrc(url);
          if (fetched != null) {
            return LyricMatchResult(
              content: fetched,
              sourceLabel: '$ruleTitle 适配',
            );
          }
        }
      }
    }
    return null;
  }

  /// 远程抓取 LRC 文本内容
  Future<String?> _fetchRemoteLrc(String url) async {
    try {
      final text = await AppHttpClient.instance.fetchText(
        url,
        timeoutMs: 3000,
        silent: true,
      );
      if (_isLrcText(text)) return text;
    } catch (_) {}
    return null;
  }

  /// 判定是否包含标准 LRC 时间戳 (例如: `[00:12.34]`)
  bool _isLrcText(String text) {
    if (text.isEmpty || text.length < 8) return false;
    return RegExp(r'\[\d{1,2}:\d{2}(?:\.\d{1,3})?\]').hasMatch(text);
  }

  /// 读取 `hiker://files/`、`file://` 或本地绝对路径歌词文件
  static Future<String?> readLocalLyricFile(String pathOrUri) async {
    try {
      final file = pathOrUri.startsWith('hiker://files/')
          ? (EngineFileSystemBridge.resolveReadableHikerFile(pathOrUri) ??
              EngineFileSystemBridge.resolveHikerFile(pathOrUri))
          : File(pathOrUri.startsWith('file://') ? pathOrUri.substring(7) : pathOrUri);
      if (file != null && await file.exists()) {
        return await file.readAsString();
      }
    } catch (_) {}
    return null;
  }
}
