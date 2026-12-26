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

  /// 精准判定 JS 源码是否为 drpy2 / FongMi / CommonJS 视频爬虫源（防止误吞海阔普通脚本）
  static bool looksLikeDrpyOrFongMiJs(String rawCode) {
    final code = rawCode.trim();
    if (code.isEmpty) return false;
    final hasDrpyRule = RegExp(r'(^|\n)\s*(var|let|const)\s+rule\s*=\s*\{').hasMatch(code);
    if (hasDrpyRule) {
      final drpyHints = ['host', 'homeUrl', 'class_parse', 'class_name', '推荐', '一级', '二级', '搜索', 'play_parse', 'lazy'];
      var hits = 0;
      for (final k in drpyHints) {
        if (code.contains(k)) hits++;
      }
      if (hits >= 2) return true;
    }
    final hasExport = RegExp(r'\bexport\s+default\b|\bmodule\.exports\s*=|\bexports\.home\b').hasMatch(code);
    if (hasExport) {
      final methods = [
        RegExp(r'\bhome\s*[:(]|\bhome\s*=\s*(?:async\s*)?(?:function|\()'),
        RegExp(r'\bcategory\s*[:(]|\bcategory\s*=\s*(?:async\s*)?(?:function|\()'),
        RegExp(r'\bdetail\s*[:(]|\bdetail\s*=\s*(?:async\s*)?(?:function|\()'),
        RegExp(r'\bsearch\s*[:(]|\bsearch\s*=\s*(?:async\s*)?(?:function|\()'),
        RegExp(r'\bplay\s*[:(]|\bplay\s*=\s*(?:async\s*)?(?:function|\()'),
      ];
      var mHits = 0;
      for (final re in methods) {
        if (re.hasMatch(code)) mHits++;
      }
      if (mHits >= 2) return true;
    }
    return false;
  }

  /// 识别并导入 drpy2 / FongMi 视频 JS 源至 `tvbox_js`（保存源码与路径，供自有底座直跑）
  static Future<ToolkitResourceEntry?> tryImportVideoJsSource(
    String filePathOrUrl,
    String rawCode, {
    bool persist = true,
  }) async {
    final code = rawCode.trim();
    if (!looksLikeDrpyOrFongMiJs(code)) return null;
    final cleanTarget = filePathOrUrl.split('?').first;
    final baseName = cleanTarget.trim().isNotEmpty ? p.basenameWithoutExtension(cleanTarget) : 'JS源';
    final titleMatch = RegExp(r'''title\s*:\s*['"]([^'"]{1,40})['"]''').firstMatch(code);
    final title = titleMatch?.group(1)?.trim().isNotEmpty == true ? titleMatch!.group(1)!.trim() : baseName;
    final entry = ToolkitResourceEntry(
      id: _stableId('tvbox_js', '$filePathOrUrl|$title'),
      kind: 'tvbox_js',
      domain: UnifiedSourceDomain.video,
      originType: UnifiedSourceDomain.originUserImported,
      title: title,
      baseUrl: filePathOrUrl,
      group: 'JS源',
      scriptCode: code,
      roles: const ['catalog-provider', 'searchable-source'],
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    if (persist) {
      await DslResourceSourceStore.upsert(entry);
    }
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
