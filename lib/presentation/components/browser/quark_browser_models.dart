import 'package:flutter/material.dart';
import '../../../core/browser/browser_dsl_store.dart';

/// 夸克风浏览器标签页状态模型（纯前端内存会话态）。
class QuarkTabEntry {
  final String id;
  String title;
  String url;
  String ua;
  bool loading;
  int progress;
  bool canGoBack;
  bool canGoForward;
  bool muted;
  bool pinnedAudio;
  String detectedMedia;
  Map<String, String> detectedMediaHeaders;

  QuarkTabEntry({
    required this.id,
    this.title = '起始页',
    this.url = 'about:blank',
    this.ua = 'desktop',
    this.loading = false,
    this.progress = 100,
    this.canGoBack = false,
    this.canGoForward = false,
    this.muted = false,
    this.pinnedAudio = false,
    this.detectedMedia = '',
    this.detectedMediaHeaders = const {},
  });

  bool get isStartPage => url.trim().isEmpty || url.trim().toLowerCase() == 'about:blank';

  String get displayTitle {
    if (isStartPage) return '新标签页';
    final t = title.trim();
    if (t.isNotEmpty && t != '起始页') return t;
    final host = Uri.tryParse(url)?.host ?? '';
    return host.isNotEmpty ? host : url;
  }

  String get displayHost {
    if (isStartPage) return '起始页';
    return Uri.tryParse(url)?.host ?? url;
  }
}

/// 搜索引擎选项（全部由外部 DSL 规则传入，客户端零硬编码商业域名）。
class QuarkEngineOption {
  final String label;
  final String urlTemplate;

  const QuarkEngineOption({required this.label, required this.urlTemplate});

  static List<QuarkEngineOption> parseList(dynamic raw) {
    if (raw is! List) return const [];
    final out = <QuarkEngineOption>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final tpl = '${item['value'] ?? item['url'] ?? item['searchTemplate'] ?? ''}'.trim();
      final label = '${item['label'] ?? item['title'] ?? item['name'] ?? ''}'.trim();
      if (tpl.isEmpty || label.isEmpty) continue;
      final lower = tpl.toLowerCase();
      if (!lower.startsWith('http://') && !lower.startsWith('https://')) continue;
      out.add(QuarkEngineOption(label: label, urlTemplate: tpl));
    }
    return out;
  }
}

/// 起始页快捷图标项（来源：外部 DSL `bookmarks` + 用户 `BrowserDslStore` 收藏）。
class QuarkShortcutItem {
  final String id;
  final String title;
  final String url;
  final String group;
  final bool isUserSaved;

  const QuarkShortcutItem({
    required this.id,
    required this.title,
    required this.url,
    this.group = '',
    this.isUserSaved = false,
  });

  static List<QuarkShortcutItem> parseExternal(dynamic raw) {
    if (raw is! List) return const [];
    final out = <QuarkShortcutItem>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final url = '${item['url'] ?? ''}'.trim();
      final title = '${item['title'] ?? item['name'] ?? ''}'.trim();
      if (url.isEmpty || title.isEmpty) continue;
      out.add(QuarkShortcutItem(
        id: '${item['id'] ?? url.hashCode}',
        title: title,
        url: url,
        group: '${item['group'] ?? item['groupId'] ?? ''}',
        isUserSaved: false,
      ));
    }
    return out;
  }

  static QuarkShortcutItem fromBookmark(BrowserBookmark bm) => QuarkShortcutItem(
        id: bm.id,
        title: bm.title,
        url: bm.url,
        group: bm.groupId,
        isUserSaved: true,
      );

  /// 根据标题或域名稳定映射柔和徽章底色（无随机闪烁）。
  Color resolveBadgeColor(ColorScheme cs) {
    const palette = [
      Color(0xFF3B82F6),
      Color(0xFF10B981),
      Color(0xFF6366F1),
      Color(0xFFF59E0B),
      Color(0xFFEC4899),
      Color(0xFF06B6D4),
      Color(0xFF8B5CF6),
      Color(0xFF14B8A6),
    ];
    final key = url.isNotEmpty ? (Uri.tryParse(url)?.host ?? title) : title;
    return key.isEmpty ? cs.primary : palette[key.hashCode.abs() % palette.length];
  }

  String get monogram {
    final t = title.trim();
    return t.isEmpty ? 'W' : t.characters.first.toUpperCase();
  }
}
