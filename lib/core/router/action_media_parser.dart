import 'dart:convert';
import 'action_models.dart';

/// 动作路由音视频多媒体嗅探与请求头解析器
class ActionMediaParser {
  static final audioMarker = RegExp(
    r'#(?:is(?:Audio|Music)(?:=true)?|isVideo=false)#',
    caseSensitive: false,
  );
  static final videoMarker = RegExp(r'#isVideo(?:=true)?#', caseSensitive: false);
  static final audioProtocol = RegExp(
    r'^(?:(?:music|audio|sound|radio)://|hiker://audio(?:\?|$))',
    caseSensitive: false,
  );
  static final videoProtocol = RegExp(r'^(?:video://|hiker://video\??)', caseSensitive: false);

  /// 快速判断是否为音视频多媒体直链
  static bool isMediaUrl(String rawUrl) => parseMediaNavigation(rawUrl) != null;

  /// 判断字符串是否为 JSON 对象或数组
  static bool isJsonPayload(String text) {
    if (!text.startsWith('{') && !text.startsWith('[')) return false;
    try {
      final decoded = jsonDecode(text);
      return decoded is Map || decoded is List;
    } catch (_) {
      return false;
    }
  }

  /// 解析多媒体导航动作
  static HikerNavigation? parseMediaNavigation(
    String rawUrl, {
    bool preferAudio = false,
    HikerScriptAction? Function(String)? scriptActionParser,
  }) {
    final url = rawUrl.trim();
    final entries = parsePlaybackPayload(url, scriptActionParser: scriptActionParser);
    if (entries.isNotEmpty) {
      final first = entries.first;
      final kind = _parseSingleMedia(first.rawUrl ?? first.url, preferAudio, scriptActionParser)?.kind;
      return HikerNavigation(
        kind: kind ?? (preferAudio ? HikerNavKind.audio : HikerNavKind.video),
        url: url,
      );
    }
    return _parseSingleMedia(url, preferAudio, scriptActionParser);
  }

  static HikerNavigation? _parseSingleMedia(
    String url,
    bool preferAudio,
    HikerScriptAction? Function(String)? scriptActionParser,
  ) {
    if (url.isEmpty ||
        url.startsWith('{') ||
        url.startsWith('[') ||
        url.contains('@rule=') ||
        url.contains('@lazyRule=')) return null;

    if (videoProtocol.hasMatch(url) || videoMarker.hasMatch(url)) {
      final target = url.startsWith('hiker://video?url=')
          ? (Uri.tryParse(url)?.queryParameters['url'] ?? url)
          : url.replaceFirst(videoProtocol, '');
      return HikerNavigation(
        kind: HikerNavKind.video,
        url: target.replaceAll(videoMarker, '').trim(),
      );
    }
    if (audioProtocol.hasMatch(url) || audioMarker.hasMatch(url)) {
      return HikerNavigation(kind: HikerNavKind.audio, url: url);
    }

    final path = extractUrlAndHeaders(url, scriptActionParser: scriptActionParser)
        .url
        .split(RegExp(r'[?#]'))
        .first
        .toLowerCase();
    if (RegExp(r'\.(?:mp3|m4a|m4b|flac|aac|wav|ogg|oga|opus|wma|ape|amr)$').hasMatch(path)) {
      return HikerNavigation(kind: HikerNavKind.audio, url: url);
    }
    if (path.endsWith('.m3u8') || path.contains('/hls/')) {
      return HikerNavigation(
        kind: preferAudio ? HikerNavKind.audio : HikerNavKind.video,
        url: url,
      );
    }
    if (RegExp(r'\.(?:mp4|flv|mkv|webm|ts|mov|avi|wmv|rmvb|mpd)$').hasMatch(path) ||
        RegExp(r'^(?:rtmp|rtsp|edl)://', caseSensitive: false).hasMatch(url)) {
      return HikerNavigation(kind: HikerNavKind.video, url: url);
    }
    return null;
  }

  static Map<String, String> asHeadersMap(dynamic value) {
    if (value == null) return {};
    if (value is String) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return {};
      try {
        return asHeadersMap(jsonDecode(trimmed));
      } catch (_) {
        return {};
      }
    }
    if (value is Map) {
      final out = <String, String>{};
      value.forEach((k, v) {
        final key = k?.toString().trim() ?? '';
        final val = v?.toString().trim() ?? '';
        if (key.isNotEmpty && val.isNotEmpty) {
          out[key] = val;
        }
      });
      return out;
    }
    return {};
  }

  /// 解析多线路/多清晰度播放载荷 (兼容 {"urls":[...],"names":[...],"headers":[...]}、{"url":...} 等)
  static List<HikerPlaybackEntry> parsePlaybackPayload(
    String rawPayload, {
    String fallbackTitle = '默认线路',
    HikerScriptAction? Function(String)? scriptActionParser,
  }) {
    final trimmed = rawPayload.trim();
    if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) {
      return const [];
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      return const [];
    }
    return _extractPlaybackEntries(decoded, fallbackTitle: fallbackTitle, scriptActionParser: scriptActionParser);
  }

  static List<HikerPlaybackEntry> _extractPlaybackEntries(
    dynamic value, {
    required String fallbackTitle,
    HikerScriptAction? Function(String)? scriptActionParser,
  }) {
    if (value is List) {
      final out = <HikerPlaybackEntry>[];
      for (final item in value) {
        out.addAll(_extractPlaybackEntries(item, fallbackTitle: fallbackTitle, scriptActionParser: scriptActionParser));
      }
      return out;
    }
    if (value is! Map) return const [];

    final record = Map<String, dynamic>.from(value);
    for (final nestedKey in const ['data', 'result', 'play_info', 'playInfo']) {
      final nestedVal = record[nestedKey];
      if (nestedVal is Map || nestedVal is List) {
        final nested = _extractPlaybackEntries(nestedVal, fallbackTitle: fallbackTitle, scriptActionParser: scriptActionParser);
        if (nested.isNotEmpty) return nested;
      }
    }

    final rawUrlValue = record['urls'] ?? record['url'] ?? record['play_url'] ?? record['playUrl'];
    if (rawUrlValue == null) return const [];

    final names = record['names'] is List ? (record['names'] as List) : const [];
    dynamic rawHeaders = record['headers'];
    if (rawHeaders is String) {
      try {
        rawHeaders = jsonDecode(rawHeaders);
      } catch (_) {}
    }
    final headerList = rawHeaders is List ? rawHeaders : null;
    dynamic headerAt(int index) =>
        headerList == null ? rawHeaders : (index < headerList.length ? headerList[index] : null);

    final urls = <String>[];
    final labels = <String>[];
    final entryHeaders = <Map<String, String>>[];

    final urlPrefix = RegExp(r'^(?:[a-zA-Z][a-zA-Z0-9+.-]*:|//|[\[{]|@?lazyRule=|@?lazy=|\()');
    final isPairedArray = rawUrlValue is List &&
        names.isEmpty &&
        rawUrlValue.length >= 2 &&
        rawUrlValue.length % 2 == 0 &&
        rawUrlValue[1] is String &&
        RegExp(r'^https?://', caseSensitive: false).hasMatch(rawUrlValue[1].toString().trim()) &&
        rawUrlValue[0] is String &&
        !urlPrefix.hasMatch(rawUrlValue[0].toString().trim());

    if (isPairedArray) {
      for (int i = 0; i < rawUrlValue.length; i += 2) {
        final qTitle = rawUrlValue[i]?.toString().trim() ?? '';
        final qUrl = rawUrlValue[i + 1]?.toString().trim() ?? '';
        if (qUrl.isEmpty) continue;
        final hRaw = headerAt(headerList?.length == rawUrlValue.length ? i + 1 : i ~/ 2);
        urls.add(qUrl);
        labels.add(qTitle.isNotEmpty ? qTitle : fallbackTitle);
        entryHeaders.add(asHeadersMap(hRaw));
      }
    } else if (rawUrlValue is List) {
      for (int i = 0; i < rawUrlValue.length; i++) {
        final elem = rawUrlValue[i];
        if (elem is Map) {
          final obj = Map<String, dynamic>.from(elem);
          final itemUrl = (obj['url'] ?? obj['play_url'] ?? obj['playUrl'] ?? obj['src'] ?? '').toString().trim();
          final itemTitle = (obj['title'] ?? obj['name'] ?? obj['quality'] ?? obj['label'] ?? '').toString().trim();
          final hMap = asHeadersMap(obj['headers'] ?? headerAt(i));
          if (itemUrl.isNotEmpty) {
            urls.add(itemUrl);
            labels.add(itemTitle.isNotEmpty ? itemTitle : (i < names.length ? names[i].toString().trim() : '线路${i + 1}'));
            entryHeaders.add(hMap);
          }
        } else {
          final itemUrl = elem?.toString().trim() ?? '';
          if (itemUrl.isEmpty) continue;
          final rawName = i < names.length ? names[i]?.toString().trim() ?? '' : '';
          final hRaw = headerAt(i);
          urls.add(itemUrl);
          labels.add(rawName.isNotEmpty ? rawName : (rawUrlValue.length > 1 ? '线路${i + 1}' : fallbackTitle));
          entryHeaders.add(asHeadersMap(hRaw));
        }
      }
    } else {
      final singleUrl = rawUrlValue.toString().trim();
      if (singleUrl.isNotEmpty) {
        final rawName = names.isNotEmpty ? names.first?.toString().trim() ?? '' : '';
        final hRaw = headerAt(0);
        urls.add(singleUrl);
        labels.add(rawName.isNotEmpty ? rawName : fallbackTitle);
        entryHeaders.add(asHeadersMap(hRaw));
      }
    }

    final seen = <String>{};
    final result = <HikerPlaybackEntry>[];
    for (int i = 0; i < urls.length; i++) {
      final raw = urls[i].trim();
      if (raw.startsWith('{') || raw.startsWith('[')) {
        for (final child in parsePlaybackPayload(raw, fallbackTitle: labels[i], scriptActionParser: scriptActionParser)) {
          if (seen.add(child.url)) {
            result.add(HikerPlaybackEntry(
              label: child.label,
              url: child.url,
              headers: {...entryHeaders[i], ...child.headers},
              rawUrl: child.rawUrl,
            ));
          }
        }
        continue;
      }
      final isScript = scriptActionParser != null && scriptActionParser(raw) != null;
      final source = isScript
          ? HikerUrlWithHeaders(url: raw, headers: entryHeaders[i])
          : extractUrlAndHeaders(raw, initialHeaders: entryHeaders[i], scriptActionParser: scriptActionParser);
      if (source.url.isEmpty || !seen.add(source.url)) continue;
      result.add(HikerPlaybackEntry(
        url: source.url,
        label: labels[i],
        headers: source.headers,
        rawUrl: raw,
      ));
    }
    return result;
  }

  /// 剥离修饰符及请求头后缀 (;{Referer@...} / ;{"User-Agent":...})，返回纯净播放地址与 HTTP Header
  static HikerUrlWithHeaders extractUrlAndHeaders(
    String rawUrl, {
    Map<String, String>? initialHeaders,
    HikerScriptAction? Function(String)? scriptActionParser,
  }) {
    final headers = <String, String>{...?initialHeaders};
    void putHeader(String key, String value) {
      headers.removeWhere((name, _) => name.toLowerCase() == key.toLowerCase());
      headers[key] = value;
    }

    var cleanUrl = rawUrl
        .trim()
        .replaceAll(
          RegExp(r'#(?:noLoading|noHistory|noRecordHistory|isVideo=true|isVideo|immersiveTheme)#', caseSensitive: false),
          '',
        )
        .trim();

    cleanUrl = cleanUrl.replaceAll(audioMarker, '');
    if (audioProtocol.hasMatch(cleanUrl)) {
      final wrapped = cleanUrl.startsWith('hiker://audio?url=')
          ? Uri.tryParse(cleanUrl)?.queryParameters['url']
          : null;
      cleanUrl = wrapped ?? cleanUrl.replaceFirst(audioProtocol, '');
    }

    if (cleanUrl.isEmpty) {
      return HikerUrlWithHeaders(url: '', headers: headers);
    }

    final headerMatch = RegExp(
      r'''(?:[;@]\s*(?:%7B|\{)\s*["']?([a-zA-Z0-9_-]+)["']?\s*[@=:]|[;@]\s*(Headers|User-Agent|Referer|Origin|Cookie|Authorization|Accept|Host)\s*[@=])''',
      caseSensitive: false,
    ).firstMatch(cleanUrl);

    if (headerMatch != null) {
      final rawHeaderPart = cleanUrl.substring(headerMatch.start);
      cleanUrl = cleanUrl.substring(0, headerMatch.start).trim();

      final atJson = RegExp(r'^@Headers\s*=\s*', caseSensitive: false).firstMatch(rawHeaderPart);
      if (atJson != null) {
        asHeadersMap(rawHeaderPart.substring(atJson.end)).forEach(putHeader);
        return HikerUrlWithHeaders(url: cleanUrl, headers: headers);
      }

      final innerContent = rawHeaderPart
          .replaceFirst(RegExp(r'^[;@]\s*(?:%7B|\{)?', caseSensitive: false), '')
          .replaceFirst(RegExp(r'(?:%7D|\})+\s*$', caseSensitive: false), '')
          .trim();

      Map<String, dynamic>? parsedJson;
      try {
        final jsonCandidate = innerContent.startsWith('{') ? innerContent : '{$innerContent}';
        final decoded = jsonDecode(jsonCandidate);
        if (decoded is Map<String, dynamic>) {
          parsedJson = decoded;
        }
      } catch (_) {}

      if (parsedJson != null) {
        parsedJson.forEach((k, v) {
          if (v != null && k.trim().isNotEmpty) {
            putHeader(k.trim(), v.toString().trim());
          }
        });
      } else {
        final delimiter = rawHeaderPart.startsWith('@') && !rawHeaderPart.startsWith('@{')
            ? RegExp(
                r'(?:@|&&?)(?=(?:User-Agent|Referer|Origin|Cookie|Authorization|Accept|Host)\s*[@=])|\r?\n',
                caseSensitive: false)
            : RegExp(r'&&(?=[a-zA-Z0-9_-]+\s*[@=:])|&(?=[a-zA-Z0-9_-]+\s*@)|\r?\n');
        for (final pair in innerContent.split(delimiter)) {
          final trimmedPair = pair.trim();
          if (trimmedPair.isEmpty) continue;
          final pMatch = RegExp(
            r'''^["']?([a-zA-Z0-9_-]+)["']?\s*[@=:]\s*["']?([\s\S]*?)["']?$''',
          ).firstMatch(trimmedPair);
          if (pMatch != null) {
            final key = pMatch.group(1)!.trim();
            final val = pMatch.group(2)!.trim();
            if (key.isNotEmpty && val.isNotEmpty) {
              putHeader(key, val);
            }
          }
        }
      }
    } else {
      final fallbackMatch = RegExp(r'[;@]\s*(?:%7B|\{)[\s\S]*$', caseSensitive: false).firstMatch(cleanUrl);
      if (fallbackMatch != null) {
        cleanUrl = cleanUrl.substring(0, fallbackMatch.start).trim();
      }
    }

    return HikerUrlWithHeaders(url: cleanUrl, headers: headers);
  }
}
