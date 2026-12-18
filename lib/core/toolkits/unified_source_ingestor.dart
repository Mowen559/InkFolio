import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'dsl_resource_source_store.dart';
import 'host_source_provider_materializer.dart';
import 'toolkit_models.dart';
import 'unified_source_domain.dart';

/// 统一入口源嗅探导入器（跨 .js 自定义音频脚本 / 声明式音频 JSON 归域纳管至宿主源中枢）
class UnifiedSourceIngestor {
  UnifiedSourceIngestor._();

  static String _stableId(String prefix, String key) {
    final digest = md5.convert(utf8.encode('$prefix|$key')).toString().substring(0, 12);
    return '${prefix}_$digest';
  }

  /// 尝试将 `.js` 文本识别为自定义音频脚本源并写入墨海本体源中枢
  static Future<ToolkitResourceEntry?> tryImportJsSource(
    String filePathOrUrl,
    String rawCode, {
    bool forceAudioScript = false,
  }) async {
    final code = rawCode.trim();
    if (code.isEmpty) return null;
    final meta = AudioScriptMetadata.parse(code);
    if (!forceAudioScript && !meta.looksLikeAudioScript) return null;

    final baseName = filePathOrUrl.trim().isNotEmpty
        ? p.basenameWithoutExtension(filePathOrUrl.split('?').first)
        : '自定义音源';
    final title = meta.name.isNotEmpty ? meta.name : baseName;
    final entry = ToolkitResourceEntry(
      id: _stableId('audiosrc', '${title}_${code.length}_${meta.version}'),
      kind: 'audio_custom_script',
      domain: UnifiedSourceDomain.audio,
      originType: UnifiedSourceDomain.originUserImported,
      title: title,
      baseUrl: filePathOrUrl.startsWith('http') ? filePathOrUrl : '',
      group: meta.author.isNotEmpty ? '自定义音源 · ${meta.author}' : '音乐音源',
      ext: meta.platforms.join(','),
      scriptCode: code,
      roles: const ['audio-resolver'],
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await DslResourceSourceStore.upsert(entry);
    await HostSourceProviderMaterializer.refresh();
    return entry;
  }

  /// 尝试识别声明式音频源 JSON（单条或 `{domain: "audio", sources: [...]}`）并入库
  static Future<List<ToolkitResourceEntry>> tryImportAudioJson(
    dynamic decoded, {
    String fallbackTitle = '音频源',
  }) async {
    if (decoded is! Map) return const [];
    final kind = '${decoded['kind'] ?? ''}'.trim();
    final domain = '${decoded['domain'] ?? ''}'.trim().toLowerCase();
    final isAudioManifest = kind == 'AudioSource' || kind == 'AudioFeed' || domain == 'audio';
    if (!isAudioManifest) return const [];

    final rawList = decoded['sources'] is List ? (decoded['sources'] as List).whereType<Map>().toList() : [decoded];
    final imported = <ToolkitResourceEntry>[];
    final now = DateTime.now().millisecondsSinceEpoch;
    for (var i = 0; i < rawList.length; i++) {
      final m = Map<String, dynamic>.from(rawList[i]);
      final url = '${m['url'] ?? m['baseUrl'] ?? ''}'.trim();
      final title = '${m['title'] ?? m['name'] ?? fallbackTitle}'.trim();
      if (title.isEmpty || (url.isEmpty && '${m['scriptCode'] ?? ''}'.trim().isEmpty)) continue;
      final itemKind = '${m['kind'] ?? (url.endsWith('.js') ? 'audio_custom_script' : 'audio_api')}'.trim();
      final roles = m['roles'] is List
          ? (m['roles'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList()
          : UnifiedSourceDomain.inferDefaultRoles(itemKind, UnifiedSourceDomain.audio);
      final entry = ToolkitResourceEntry(
        id: '${m['id'] ?? ''}'.trim().isNotEmpty
            ? '${m['id']}'.trim()
            : _stableId('audiojson', '$title|$url|$i'),
        kind: itemKind,
        domain: UnifiedSourceDomain.audio,
        originType: UnifiedSourceDomain.originUserImported,
        title: title,
        baseUrl: url,
        group: '${m['group'] ?? '音乐音源'}'.trim(),
        ext: '${m['ext'] ?? ''}'.trim(),
        scriptCode: '${m['scriptCode'] ?? ''}',
        roles: roles,
        sortOrder: int.tryParse('${m['priority'] ?? ''}') ?? ((i + 1) * 10),
        updatedAtMs: now,
      );
      imported.add(entry);
    }
    if (imported.isNotEmpty) {
      await DslResourceSourceStore.upsertAll(imported);
      await HostSourceProviderMaterializer.refresh();
    }
    return imported;
  }

  /// 尝试识别有声书 / 小说书源 / 漫画图源 JSON 清单（单条、数组或 `{domain, sources}`）并归域入库
  static Future<List<ToolkitResourceEntry>> tryImportDomainJson(
    dynamic decoded, {
    String fallbackTitle = '外部数据源',
  }) async {
    final audioEntries = await tryImportAudioJson(decoded, fallbackTitle: fallbackTitle);
    if (audioEntries.isNotEmpty) return audioEntries;

    String? defaultDomain;
    List<Map<String, dynamic>> rawItems = const [];
    if (decoded is List) {
      rawItems = decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } else if (decoded is Map) {
      final root = Map<String, dynamic>.from(decoded);
      final rawDom = '${root['domain'] ?? ''}'.trim().toLowerCase();
      final rootKind = '${root['kind'] ?? ''}'.trim();
      if (rawDom == 'audiobook' || rootKind == 'AudiobookSource') defaultDomain = UnifiedSourceDomain.audiobook;
      if (rawDom == 'novel' || rawDom == 'book' || rootKind == 'BookSource') defaultDomain = UnifiedSourceDomain.novel;
      if (rawDom == 'comic' || rawDom == 'manga' || rootKind == 'ComicSource') defaultDomain = UnifiedSourceDomain.comic;
      rawItems = root['sources'] is List
          ? (root['sources'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : [root];
    }
    if (rawItems.isEmpty) return const [];

    final imported = <ToolkitResourceEntry>[];
    final now = DateTime.now().millisecondsSinceEpoch;
    for (var i = 0; i < rawItems.length; i++) {
      final m = rawItems[i];
      final resolved = _parseDomainManifestItem(m, fallbackTitle: fallbackTitle, defaultDomain: defaultDomain, index: i, now: now);
      if (resolved != null) imported.add(resolved);
    }
    if (imported.isNotEmpty) {
      await DslResourceSourceStore.upsertAll(imported);
      await HostSourceProviderMaterializer.refresh();
    }
    return imported;
  }

  static ToolkitResourceEntry? _parseDomainManifestItem(
    Map<String, dynamic> m, {
    required String fallbackTitle,
    String? defaultDomain,
    required int index,
    required int now,
  }) {
    final explicitDomain = '${m['domain'] ?? defaultDomain ?? ''}'.trim().toLowerCase();
    final kindRaw = '${m['kind'] ?? ''}'.trim();
    final bookUrl = '${m['bookSourceUrl'] ?? ''}'.trim();
    final comicUrl = '${m['comicSourceUrl'] ?? ''}'.trim();
    final abUrl = '${m['audiobookSourceUrl'] ?? ''}'.trim();
    final genericUrl = '${m['url'] ?? m['baseUrl'] ?? ''}'.trim();
    final isAudioBookType = '${m['bookSourceType'] ?? ''}'.trim() == '1';

    String? domain;
    String? entryKind;
    String url = '';
    if (abUrl.isNotEmpty || explicitDomain == 'audiobook' || kindRaw == 'AudiobookSource' || kindRaw == 'audiobook_source' || (bookUrl.isNotEmpty && isAudioBookType)) {
      domain = UnifiedSourceDomain.audiobook;
      entryKind = 'audiobook_source';
      url = abUrl.isNotEmpty ? abUrl : (bookUrl.isNotEmpty ? bookUrl : genericUrl);
    } else if (comicUrl.isNotEmpty || explicitDomain == 'comic' || explicitDomain == 'manga' || kindRaw == 'ComicSource' || kindRaw == 'comic_source') {
      domain = UnifiedSourceDomain.comic;
      entryKind = 'comic_source';
      url = comicUrl.isNotEmpty ? comicUrl : genericUrl;
    } else if (bookUrl.isNotEmpty || explicitDomain == 'novel' || explicitDomain == 'book' || kindRaw == 'BookSource' || kindRaw == 'book_source') {
      domain = UnifiedSourceDomain.novel;
      entryKind = 'book_source';
      url = bookUrl.isNotEmpty ? bookUrl : genericUrl;
    }
    if (domain == null || entryKind == null) return null;

    final title = '${m['title'] ?? m['name'] ?? m['audiobookSourceName'] ?? m['comicSourceName'] ?? m['bookSourceName'] ?? fallbackTitle}'.trim();
    final scriptCode = '${m['scriptCode'] ?? ''}'.trim();
    if (title.isEmpty || (url.isEmpty && scriptCode.isEmpty)) return null;

    final roles = m['roles'] is List
        ? (m['roles'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList()
        : UnifiedSourceDomain.inferDefaultRoles(entryKind, domain);
    final rawId = '${m['id'] ?? ''}'.trim();
    final rawGroup = '${m['group'] ?? m['bookSourceGroup'] ?? ''}'.trim();
    return ToolkitResourceEntry(
      id: rawId.isNotEmpty ? rawId : _stableId(entryKind, '$title|$url|$index'),
      kind: entryKind,
      domain: domain,
      originType: UnifiedSourceDomain.originUserImported,
      title: title,
      baseUrl: url,
      group: rawGroup.isNotEmpty ? rawGroup : UnifiedSourceDomain.labelForDomain(domain),
      ext: '${m['ext'] ?? ''}'.trim(),
      scriptCode: scriptCode.isNotEmpty ? scriptCode : jsonEncode(m),
      roles: roles,
      sortOrder: int.tryParse('${m['priority'] ?? m['customOrder'] ?? ''}') ?? ((index + 1) * 10),
      updatedAtMs: now,
    );
  }

  /// 判断 `.txt` 文本是否为纯小说正文或非源非规则纯文本，防止被误当作单页规则解析报错
  static bool isPlainProseOrNonRuleText(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return true;
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) return false;
    if (trimmed.startsWith('hiker://') || trimmed.startsWith('海阔视界')) return false;
    final hasRuleMarkers = trimmed.contains('"ruleOrder"') ||
        trimmed.contains('"find_rule"') ||
        trimmed.contains('js:') ||
        trimmed.contains('=>');
    return !hasRuleMarkers;
  }

  /// 从本地路径读取并在匹配音频脚本时直接纳管
  static Future<ToolkitResourceEntry?> tryImportJsFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) return null;
    final raw = await file.readAsString();
    return tryImportJsSource(filePath, raw);
  }
}
