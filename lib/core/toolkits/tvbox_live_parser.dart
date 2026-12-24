import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'toolkit_models.dart';
import 'tvbox_config_decryptor.dart';

/// TVBox 配置文件与 M3U / TXT 直播列表纯白盒解析器
class TvBoxLiveParser {
  TvBoxLiveParser._();

  static String stableId(String prefix, String seed) {
    final digest = md5.convert(utf8.encode(seed)).toString().substring(0, 12);
    return '${prefix}_$digest';
  }

  /// 剥离 TVBox JSON 中常见的单行/块注释（安全跳过字符串字面量，防止误删 `https://`）
  static String stripJsonComments(String raw) {
    final out = StringBuffer();
    var inStr = false;
    var escaped = false;
    var inLineComment = false;
    var inBlockComment = false;

    for (var i = 0; i < raw.length; i++) {
      final ch = raw[i];
      final next = i + 1 < raw.length ? raw[i + 1] : '';
      if (inLineComment) {
        if (ch == '\n' || ch == '\r') {
          inLineComment = false;
          out.write(ch);
        }
        continue;
      }
      if (inBlockComment) {
        if (ch == '*' && next == '/') {
          inBlockComment = false;
          i++;
        }
        continue;
      }
      if (inStr) {
        out.write(ch);
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inStr = false;
        }
        continue;
      }
      if (ch == '"') {
        inStr = true;
        out.write(ch);
        continue;
      }
      if (ch == '/' && next == '/') {
        inLineComment = true;
        i++;
        continue;
      }
      if (ch == '/' && next == '*') {
        inBlockComment = true;
        i++;
        continue;
      }
      if (ch == '#' && (i == 0 || raw[i - 1] == '\n' || raw[i - 1] == '\r')) {
        inLineComment = true;
        continue;
      }
      out.write(ch);
    }
    return out.toString();
  }

  static bool looksLikeTvBoxConfig(dynamic decoded) =>
      decoded is Map &&
      (decoded['sites'] is List ||
          decoded['lives'] is List ||
          decoded['urls'] is List);

  /// 解析 TVBox 多仓订阅列表 (`urls: [{name, url}]`)
  static List<Map<String, String>> parseMultiRepoEntries(String rawText,
      {List<int>? rawBytes}) {
    final decrypted =
        TvBoxConfigDecryptor.decryptToJsonText(rawText, rawBytes: rawBytes);
    final cleaned =
        stripJsonComments(decrypted.replaceFirst('\uFEFF', '').trim());
    final decoded = jsonDecode(cleaned);
    if (decoded is! Map || decoded['urls'] is! List) return const [];
    final out = <Map<String, String>>[];
    for (final item in decoded['urls'] as List) {
      if (item is! Map) continue;
      final url = '${item['url'] ?? ''}'.trim();
      final name = '${item['name'] ?? url}'.trim();
      if (url.isNotEmpty) {
        out.add({'name': name, 'url': url});
      }
    }
    return out;
  }

  /// 解析 `clan://` / `assets://` / `pkg://` / `./` 等本地与相对协议地址（保留 `;md5;` 校验尾标）
  static String resolveTvBoxResourcePath(String rawPath,
      {String? baseDir, String? sourceUrl}) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty) return trimmed;
    final md5Match = RegExp(r'(;md5;[a-fA-F0-9]+)$').firstMatch(trimmed);
    final md5Suffix = md5Match?.group(1) ?? '';
    final mainPart = md5Suffix.isNotEmpty
        ? trimmed.substring(0, trimmed.length - md5Suffix.length).trim()
        : trimmed;
    if (mainPart.startsWith('http://') || mainPart.startsWith('https://')) {
      return trimmed;
    }
    String rel = mainPart;
    if (rel.startsWith('clan://localhost/')) {
      rel = rel.substring('clan://localhost/'.length);
    } else if (rel.startsWith('clan://')) {
      rel = rel.substring('clan://'.length);
    } else if (rel.startsWith('assets://')) {
      rel = rel.substring('assets://'.length);
    } else if (rel.startsWith('pkg://')) {
      rel = rel.substring('pkg://'.length);
    } else if (rel.startsWith('file://')) {
      final fUri = Uri.tryParse(rel);
      rel = fUri != null ? fUri.toFilePath() : rel.substring('file://'.length);
    }
    if (rel.startsWith('/') || RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(rel)) {
      return '$rel$md5Suffix';
    }
    final cleanRel = rel.replaceFirst(RegExp(r'^\.?[\\/]+'), '');
    if (baseDir != null && baseDir.trim().isNotEmpty) {
      return '${p.normalize(p.join(baseDir, cleanRel))}$md5Suffix';
    }
    if (sourceUrl != null &&
        (sourceUrl.startsWith('http://') || sourceUrl.startsWith('https://'))) {
      final baseUri = Uri.tryParse(sourceUrl);
      if (baseUri != null) {
        return '${baseUri.resolve(cleanRel)}$md5Suffix';
      }
    }
    return trimmed;
  }

  /// 解析 TVBox JSON 配置（支持加密配置解包、`clan://`/`assets://` 路径重写、相对路径绑定、`parses`/`flags` 提取）
  static List<ToolkitResourceEntry> parseTvBoxConfigText(
    String rawText, {
    String sourceLabel = 'TVBox配置',
    Map<String, String> localPyFilesByName = const {},
    Map<String, String> localJarFilesByName = const {},
    String? baseDir,
    String? sourceUrl,
    List<int>? rawBytes,
  }) {
    final decrypted =
        TvBoxConfigDecryptor.decryptToJsonText(rawText, rawBytes: rawBytes);
    final cleaned =
        stripJsonComments(decrypted.replaceFirst('\uFEFF', '').trim());
    final decoded = jsonDecode(cleaned);
    if (decoded is! Map) return const [];
    final out = <ToolkitResourceEntry>[];
    String resolveJar(String rawJar) {
      final trimmed = rawJar.trim();
      if (trimmed.isEmpty) return '';
      final md5Match = RegExp(r'(;md5;[a-fA-F0-9]+)$').firstMatch(trimmed);
      final md5Suffix = md5Match?.group(1) ?? '';
      final mainPart = md5Suffix.isNotEmpty
          ? trimmed.substring(0, trimmed.length - md5Suffix.length).trim()
          : trimmed;
      if (!mainPart.startsWith('http://') && !mainPart.startsWith('https://')) {
        final jarName = p.basename(mainPart.split('?').first);
        final localHit = localJarFilesByName[jarName];
        if (localHit != null && localHit.isNotEmpty) {
          return '$localHit$md5Suffix';
        }
      }
      return resolveTvBoxResourcePath(trimmed, baseDir: baseDir, sourceUrl: sourceUrl);
    }

    final globalSpider = resolveJar('${decoded['spider'] ?? ''}');

    final sites = decoded['sites'];
    if (sites is List) {
      for (final rawSite in sites) {
        if (rawSite is! Map) continue;
        final key = '${rawSite['key'] ?? ''}'.trim();
        final name = '${rawSite['name'] ?? key}'.trim();
        final rawApi = '${rawSite['api'] ?? ''}'.trim();
        final api = resolveTvBoxResourcePath(rawApi,
            baseDir: baseDir, sourceUrl: sourceUrl);
        final typeInt = int.tryParse('${rawSite['type'] ?? 0}') ?? 0;
        if (name.isEmpty || api.isEmpty) continue;

        final extRaw = rawSite['ext'];
        var extStr = extRaw is String
            ? extRaw
            : (extRaw != null ? jsonEncode(extRaw) : '');
        if (extStr.startsWith('clan://') ||
            extStr.startsWith('assets://') ||
            extStr.startsWith('pkg://') ||
            extStr.startsWith('./')) {
          extStr = resolveTvBoxResourcePath(extStr,
              baseDir: baseDir, sourceUrl: sourceUrl);
        }
        final rawSiteJar = '${rawSite['jar'] ?? ''}'.trim();
        final siteJar = rawSiteJar.isNotEmpty ? resolveJar(rawSiteJar) : globalSpider;

        final lowerApi = api.toLowerCase();
        final lowerExt = extStr.toLowerCase();
        if (lowerApi.endsWith('.py') ||
            lowerApi.contains('.py?') ||
            typeInt == 3 && localPyFilesByName.containsKey(p.basename(api))) {
          final pyName = p.basename(api.split('?').first);
          final resolvedPath = localPyFilesByName[pyName] ?? api;
          out.add(ToolkitResourceEntry(
            id: stableId('tvbox_py', '$sourceLabel|$key|$name|$resolvedPath'),
            kind: 'tvbox_py',
            title: name,
            baseUrl: resolvedPath,
            ext: extStr,
            group: sourceLabel,
          ));
        } else if (lowerApi.endsWith('.js.md5') ||
            lowerApi.contains('.js.md5?') ||
            lowerExt.endsWith('.js.md5') ||
            lowerExt.contains('.js.md5?')) {
          out.add(ToolkitResourceEntry(
            id: stableId('tvbox_cat', '$sourceLabel|$key|$name|$api'),
            kind: 'tvbox_cat',
            title: name,
            baseUrl: api,
            ext: extStr,
            group: sourceLabel,
          ));
        } else if ((lowerApi.contains('.js') ||
                lowerApi.contains('drpy2') ||
                lowerApi.contains('drpys')) &&
            (typeInt == 3 ||
                api.startsWith('http://') ||
                api.startsWith('https://') ||
                api.startsWith('.') ||
                p.isAbsolute(api))) {
          out.add(ToolkitResourceEntry(
            id: stableId('tvbox_js', '$sourceLabel|$key|$name|$api'),
            kind: 'tvbox_js',
            title: name,
            baseUrl: api,
            ext: extStr,
            group: sourceLabel,
          ));
        } else if ((typeInt == 0 || typeInt == 1 || typeInt == 4) &&
            (api.startsWith('http://') || api.startsWith('https://'))) {
          out.add(ToolkitResourceEntry(
            id: stableId('tvbox_cms', '$key|$name|$api'),
            kind: 'tvbox_cms',
            title: name,
            baseUrl: api,
            ext: extStr,
            group: sourceLabel,
          ));
        } else if (typeInt == 3 || api.startsWith('csp_')) {
          out.add(ToolkitResourceEntry(
            id: stableId('tvbox_jar', '$key|$name|$api'),
            kind: 'tvbox_jar',
            title: name,
            baseUrl: api,
            ext: extStr,
            group: sourceLabel,
            spiderUrl: siteJar,
          ));
        }
      }
    }

    final lives = decoded['lives'];
    if (lives is List) {
      for (final rawLive in lives) {
        if (rawLive is! Map) continue;
        final liveName = '${rawLive['name'] ?? 'TVBox直播'}'.trim();
        final liveUrl = '${rawLive['url'] ?? ''}'.trim();
        final channels = <Map<String, dynamic>>[];
        if (rawLive['channels'] is List) {
          for (final g in (rawLive['channels'] as List).whereType<Map>()) {
            final grp = '${g['name'] ?? '默认分组'}';
            final urls = g['urls'] is List ? g['urls'] as List : const [];
            for (final u in urls) {
              final line = '$u';
              final idx = line.indexOf(',');
              if (idx > 0) {
                channels.add({
                  'group': grp,
                  'title': line.substring(0, idx).trim(),
                  'url': line.substring(idx + 1).trim(),
                });
              }
            }
          }
        }
        if (liveUrl.isNotEmpty || channels.isNotEmpty) {
          out.add(ToolkitResourceEntry(
            id: stableId('live', '$liveName|$liveUrl'),
            kind: 'live_playlist',
            title: liveName,
            baseUrl: liveUrl,
            group: sourceLabel,
            cachedChannels: channels,
          ));
        }
      }
    }

    final globalFlags = decoded['flags'] is List
        ? (decoded['flags'] as List)
            .map((e) => '$e'.trim())
            .where((s) => s.isNotEmpty)
            .toList()
        : const <String>[];
    final rawParses = decoded['parses'];
    if (rawParses is List && rawParses.isNotEmpty) {
      final parseRows = <Map<String, dynamic>>[];
      for (final pItem in rawParses.whereType<Map>()) {
        final pUrl = '${pItem['url'] ?? ''}'.trim();
        final pName = '${pItem['name'] ?? ''}'.trim();
        final pType = int.tryParse('${pItem['type'] ?? 0}') ?? 0;
        if (pUrl.isEmpty ||
            (!pUrl.startsWith('http://') && !pUrl.startsWith('https://'))) {
          continue;
        }
        parseRows.add({
          'name': pName.isNotEmpty ? pName : '解析${parseRows.length + 1}',
          'type': pType,
          'url': pUrl,
          if (pItem['ext'] is Map)
            'ext': Map<String, dynamic>.from(pItem['ext'] as Map),
        });
      }
      if (parseRows.isNotEmpty) {
        out.add(ToolkitResourceEntry(
          id: stableId('tvbox_parses', '$sourceLabel|parses'),
          kind: 'tvbox_parses',
          title: '$sourceLabel · 解析线路',
          baseUrl: parseRows.first['url'] as String,
          group: sourceLabel,
          ext: jsonEncode({'flags': globalFlags}),
          cachedChannels: parseRows,
        ));
      }
    }
    return out;
  }

  /// 解析标准 M3U 或 TXT (`频道,URL` / `#genre#`) 直播列表文本
  static List<Map<String, dynamic>> parseLivePlaylistText(String rawText) {
    final text = rawText.replaceFirst('\uFEFF', '').trim();
    if (text.isEmpty) return const [];
    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.any((l) => l.toUpperCase().startsWith('#EXTINF'))) {
      return _parseM3uLines(lines);
    }
    return _parseTxtLines(lines);
  }

  static List<Map<String, dynamic>> _parseM3uLines(List<String> lines) {
    final out = <Map<String, dynamic>>[];
    String pendingTitle = '';
    String pendingGroup = '全部频道';
    String pendingLogo = '';
    String pendingTvgId = '';
    final pendingHeaders = <String, String>{};

    for (final line in lines) {
      if (line.startsWith('#EXTINF')) {
        pendingHeaders.clear();
        final logoMatch = RegExp(r'tvg-logo="([^"]*)"', caseSensitive: false)
            .firstMatch(line);
        final grpMatch = RegExp(r'group-title="([^"]*)"', caseSensitive: false)
            .firstMatch(line);
        final idMatch =
            RegExp(r'tvg-id="([^"]*)"', caseSensitive: false).firstMatch(line);
        pendingLogo = logoMatch?.group(1)?.trim() ?? '';
        pendingGroup = grpMatch?.group(1)?.trim() ?? '全部频道';
        pendingTvgId = idMatch?.group(1)?.trim() ?? '';
        if (pendingGroup.isEmpty) pendingGroup = '全部频道';
        final commaIdx = line.lastIndexOf(',');
        pendingTitle = commaIdx >= 0 ? line.substring(commaIdx + 1).trim() : '';
        continue;
      }
      if (line.startsWith('#EXTVLCOPT:')) {
        final option = line.substring('#EXTVLCOPT:'.length);
        final split = option.indexOf('=');
        if (split > 0) {
          final key = option.substring(0, split).trim().toLowerCase();
          final value = option.substring(split + 1).trim();
          if (key == 'http-user-agent') pendingHeaders['User-Agent'] = value;
          if (key == 'http-referrer' || key == 'http-referer') {
            pendingHeaders['Referer'] = value;
          }
        }
        continue;
      }
      if (line.startsWith('#EXTHTTP:')) {
        try {
          final decoded = jsonDecode(line.substring('#EXTHTTP:'.length));
          if (decoded is Map) {
            pendingHeaders.addAll(decoded.map((k, v) => MapEntry('$k', '$v')));
          }
        } catch (_) {}
        continue;
      }
      if (line.startsWith('#')) continue;
      if (line.contains('://')) {
        final alternatives = line
            .split('#')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        out.add({
          'title':
              pendingTitle.isNotEmpty ? pendingTitle : line.split('/').last,
          'group': pendingGroup,
          'cover': pendingLogo,
          if (pendingTvgId.isNotEmpty) 'tvgId': pendingTvgId,
          'url': alternatives.first,
          'altUrls': alternatives,
          if (pendingHeaders.isNotEmpty)
            'headers': Map<String, String>.from(pendingHeaders),
        });
        pendingTitle = '';
        pendingLogo = '';
        pendingTvgId = '';
        pendingHeaders.clear();
      }
    }
    return out;
  }

  static List<Map<String, dynamic>> _parseTxtLines(List<String> lines) {
    final out = <Map<String, dynamic>>[];
    String currentGroup = '全部频道';
    for (final line in lines) {
      if (line.startsWith('#')) continue;
      if (line.endsWith(',#genre#') || line.contains(',#genre#')) {
        currentGroup = line.split(',#genre#').first.trim();
        if (currentGroup.isEmpty) currentGroup = '全部频道';
        continue;
      }
      final sep = line.indexOf(',');
      if (sep <= 0) continue;
      final name = line.substring(0, sep).trim();
      final rawUrl = line.substring(sep + 1).trim();
      if (name.isEmpty || !rawUrl.contains('://')) continue;
      final firstUrl = rawUrl.split('#').first.trim();
      out.add({
        'title': name,
        'group': currentGroup,
        'cover': '',
        'url': firstUrl,
        'altUrls': rawUrl
            .split('#')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList(),
      });
    }
    return out;
  }
}
