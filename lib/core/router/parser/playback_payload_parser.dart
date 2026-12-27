import 'dart:convert';
import 'hiker_action_models.dart';
import 'script_action_parser.dart';

/// 音视频播放载荷解析与自定义 Header 提取器
class PlaybackPayloadParser {
  PlaybackPayloadParser._();

  static final _audioMarker = RegExp(
    r'#(?:is(?:Audio|Music)(?:=true)?|isVideo=false)#',
    caseSensitive: false,
  );
  static final _videoMarker =
      RegExp(r'#isVideo(?:=true)?#', caseSensitive: false);
  static final _audioProtocol = RegExp(
    r'^(?:(?:music|audio|sound|radio)://|hiker://audio(?:\?|$))',
    caseSensitive: false,
  );
  static final _videoProtocol =
      RegExp(r'^(?:video://|x5play://|hiker://video\??)', caseSensitive: false);

  static RegExp get audioMarkerExposed => _audioMarker;
  static RegExp get videoMarkerExposed => _videoMarker;
  static RegExp get audioProtocolExposed => _audioProtocol;
  static RegExp get videoProtocolExposed => _videoProtocol;

  static HikerNavigation? parseMediaNavigation(
    String rawUrl, {
    bool preferAudio = false,
    HikerScriptAction? Function(String)? scriptActionParser,
  }) {
    final url = rawUrl.trim();
    final entries =
        parsePlaybackPayload(url, scriptActionParser: scriptActionParser);
    if (entries.isNotEmpty) {
      final first = entries.first;
      final kind = _parseSingleMedia(first.rawUrl ?? first.url, preferAudio)?.kind ??
          (_videoProtocol.hasMatch(url) || _videoMarker.hasMatch(url)
              ? HikerNavKind.video
              : (_audioProtocol.hasMatch(url) || _audioMarker.hasMatch(url)
                  ? HikerNavKind.audio
                  : null));
      return HikerNavigation(
        kind: kind ?? (preferAudio ? HikerNavKind.audio : HikerNavKind.video),
        url: url,
      );
    }
    return _parseSingleMedia(url, preferAudio);
  }

  static HikerNavigation? _parseSingleMedia(String url, bool preferAudio) {
    if (url.isEmpty ||
        url.startsWith('{') ||
        url.startsWith('[') ||
        url.contains('@rule=') ||
        url.contains('@lazyRule=')) return null;

    if (_videoProtocol.hasMatch(url) || _videoMarker.hasMatch(url)) {
      final target = url.startsWith('hiker://video?url=')
          ? (Uri.tryParse(url)?.queryParameters['url'] ?? url)
          : url.replaceFirst(_videoProtocol, '');
      return HikerNavigation(
        kind: HikerNavKind.video,
        url: target.replaceAll(_videoMarker, '').trim(),
      );
    }
    if (_audioProtocol.hasMatch(url) || _audioMarker.hasMatch(url)) {
      return HikerNavigation(kind: HikerNavKind.audio, url: url);
    }

    final lowerRaw = url.toLowerCase();
    final lowerClean = extractUrlAndHeaders(url).url.toLowerCase();
    final path = lowerClean.split(RegExp(r'[?#]')).first;
    if (RegExp(r'\.(?:html?|jsx?|css|apk|exe|zip|png|jpe?g|gif|webp|svg|avif)$').hasMatch(path) ||
        lowerClean.contains('.mp4.jp') || lowerClean.contains('.mp4.png')) return null;
    final audioRe = RegExp(r'\.(?:mp3|m4a|m4b|flac|aac|wav|ogg|oga|opus|wma|ape|amr)(?:$|[?#&])');
    final videoRe = RegExp(r'(?:\.(?:m3u8|mp4|flv|mkv|webm|ts|mov|avi|wmv|rmvb|mpd|3gp)(?:$|[?#&])|qqbfdownload|mime=video%2f|=video_mp4)');
    if (!lowerRaw.contains('#ignoremusic=true#') && (audioRe.hasMatch(path) || audioRe.hasMatch(lowerClean))) {
      return HikerNavigation(kind: HikerNavKind.audio, url: url);
    }
    if (!lowerRaw.contains('#ignorevideo=true#') &&
        (path.contains('/hls/') || path.contains('/m3u8/') || videoRe.hasMatch(path) || videoRe.hasMatch(lowerClean) ||
            lowerRaw.contains('#ism3u8#') ||
            RegExp(r'^(?:rtmp|rtsp|edl)://', caseSensitive: false).hasMatch(url))) {
      final isHls = path.contains('/hls/') || path.contains('/m3u8/') || lowerClean.contains('.m3u8') ||
          lowerRaw.contains('#ism3u8#');
      return HikerNavigation(kind: (preferAudio && !isHls) ? HikerNavKind.audio : HikerNavKind.video, url: url);
    }
    return null;
  }

  static Map<String, String> _asHeadersMap(dynamic value) {
    if (value == null) return {};
    if (value is String) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return {};
      try {
        return _asHeadersMap(jsonDecode(trimmed));
      } catch (_) {
        return {};
      }
    }
    if (value is Map) {
      final out = <String, String>{};
      value.forEach((k, v) {
        final key = k?.toString().trim() ?? '';
        final val = sanitizeHikerHeaderValue(v?.toString() ?? '');
        if (key.isNotEmpty && val.isNotEmpty) out[key] = val;
      });
      return out;
    }
    return {};
  }

  /// 解析海阔多线路 / 多清晰度播放载荷
  static List<HikerPlaybackEntry> parsePlaybackPayload(
    String rawPayload, {
    String fallbackTitle = '默认线路',
    HikerScriptAction? Function(String)? scriptActionParser,
  }) {
    final extracted = ScriptActionParser.extractJsonPayload(rawPayload);
    if (extracted == null) return const [];
    final entries = _extractPlaybackEntries(
      extracted.decoded,
      fallbackTitle: fallbackTitle,
      scriptActionParser: scriptActionParser,
    );
    if (entries.isEmpty || extracted.suffix.isEmpty) return entries;
    final outerHeaders =
        extractUrlAndHeaders('http://hiker.suffix${extracted.suffix}').headers;
    if (outerHeaders.isEmpty) return entries;
    return entries
        .map((e) => HikerPlaybackEntry(
              label: e.label,
              url: e.url,
              headers: {...outerHeaders, ...e.headers},
              rawUrl: e.rawUrl,
              audioUrl: e.audioUrl,
              lyric: e.lyric,
              subtitles: e.subtitles,
            ))
        .toList();
  }

  static List<HikerSubtitleItem> _extractSubtitles(dynamic raw) {
    if (raw == null) return const [];
    final out = <HikerSubtitleItem>[];
    final seen = <String>{};

    void addSub(String url, [String? title]) {
      final u = url.trim();
      if (u.isEmpty || !seen.add(u)) return;
      final t = (title ?? '').trim();
      out.add(HikerSubtitleItem(
        title: t.isNotEmpty ? t : '外挂字幕 ${out.length + 1}',
        url: u,
      ));
    }

    if (raw is String) {
      final text = raw.trim();
      if (text.isEmpty) return const [];
      for (final group in text.split(r'$$$')) {
        final trimmed = group.trim();
        if (trimmed.isEmpty) continue;
        final dollarIdx = trimmed.indexOf(r'$');
        if (dollarIdx > 0 && !trimmed.substring(0, dollarIdx).contains('://')) {
          addSub(trimmed.substring(dollarIdx + 1), trimmed.substring(0, dollarIdx));
        } else {
          final hashIdx = trimmed.indexOf('#');
          if (hashIdx > 0 && !trimmed.substring(0, hashIdx).contains('://')) {
            addSub(trimmed.substring(hashIdx + 1), trimmed.substring(0, hashIdx));
          } else {
            addSub(trimmed);
          }
        }
      }
      return out;
    }

    if (raw is Map) {
      final u = (raw['url'] ?? raw['src'] ?? raw['file'] ?? '').toString();
      final t = (raw['name'] ?? raw['title'] ?? raw['label'] ?? raw['lang'] ?? '').toString();
      addSub(u, t);
      return out;
    }

    if (raw is List) {
      for (final item in raw) {
        for (final sub in _extractSubtitles(item)) {
          addSub(sub.url, sub.title);
        }
      }
    }
    return out;
  }

  static List<HikerPlaybackEntry> _extractPlaybackEntries(
    dynamic value, {
    required String fallbackTitle,
    HikerScriptAction? Function(String)? scriptActionParser,
  }) {
    if (value is List) {
      final out = <HikerPlaybackEntry>[];
      for (final item in value) {
        out.addAll(_extractPlaybackEntries(
          item,
          fallbackTitle: fallbackTitle,
          scriptActionParser: scriptActionParser,
        ));
      }
      return out;
    }
    if (value is! Map) return const [];

    final record = Map<String, dynamic>.from(value);
    final String? rootLyric =
        (record['lyric'] ?? record['lrc'])?.toString().trim();
    final List<HikerSubtitleItem> rootSubtitles = _extractSubtitles(
      record['subtitles'] ?? record['subtitle'] ?? record['subs'],
    );
    for (final nestedKey in const ['data', 'result', 'play_info', 'playInfo']) {
      final nestedVal = record[nestedKey];
      if (nestedVal is Map || nestedVal is List) {
        final nested = _extractPlaybackEntries(
          nestedVal,
          fallbackTitle: fallbackTitle,
          scriptActionParser: scriptActionParser,
        );
        if (nested.isNotEmpty) return nested;
      }
    }

    final rawUrlValue = record['urls'] ??
        record['url'] ??
        record['play_url'] ??
        record['playUrl'];
    if (rawUrlValue == null) return const [];

    final names = record['names'] is List ? (record['names'] as List) : const [];
    final rawAudioVal = record['audioUrls'] ?? record['audio_urls'] ?? record['audioUrl'] ?? record['audio_url'];
    final audioList = rawAudioVal is List
        ? rawAudioVal.map((e) => e?.toString().trim() ?? '').toList()
        : (rawAudioVal is String && rawAudioVal.trim().isNotEmpty ? [rawAudioVal.trim()] : const <String>[]);
    String? audioAt(int idx) {
      if (audioList.isEmpty) return null;
      final candidate = idx < audioList.length ? audioList[idx] : audioList.last;
      return candidate.isNotEmpty ? candidate : null;
    }
    dynamic rawHeaders = record['headers'];
    if (rawHeaders is String) {
      try {
        rawHeaders = jsonDecode(rawHeaders);
      } catch (_) {}
    }
    final headerList = rawHeaders is List ? rawHeaders : null;
    dynamic headerAt(int index) => headerList == null
        ? rawHeaders
        : (index < headerList.length ? headerList[index] : null);

    final urls = <String>[];
    final labels = <String>[];
    final entryHeaders = <Map<String, String>>[];
    final entryAudios = <String?>[];

    final urlPrefix = RegExp(
        r'^(?:[a-zA-Z][a-zA-Z0-9+.-]*:|//|[\[{]|@?lazyRule=|@?lazy=|\()');
    final isPairedArray = rawUrlValue is List &&
        names.isEmpty &&
        rawUrlValue.length >= 2 &&
        rawUrlValue.length % 2 == 0 &&
        rawUrlValue[1] is String &&
        RegExp(r'^https?://', caseSensitive: false)
            .hasMatch(rawUrlValue[1].toString().trim()) &&
        rawUrlValue[0] is String &&
        !urlPrefix.hasMatch(rawUrlValue[0].toString().trim());

    if (isPairedArray) {
      for (int i = 0; i < rawUrlValue.length; i += 2) {
        final qTitle = rawUrlValue[i]?.toString().trim() ?? '';
        final qUrl = rawUrlValue[i + 1]?.toString().trim() ?? '';
        if (qUrl.isEmpty) continue;
        final hRaw =
            headerAt(headerList?.length == rawUrlValue.length ? i + 1 : i ~/ 2);
        urls.add(qUrl);
        labels.add(qTitle.isNotEmpty ? qTitle : fallbackTitle);
        entryHeaders.add(_asHeadersMap(hRaw));
        entryAudios.add(audioAt(i ~/ 2));
      }
    } else if (rawUrlValue is List) {
      for (int i = 0; i < rawUrlValue.length; i++) {
        final elem = rawUrlValue[i];
        if (elem is Map) {
          final obj = Map<String, dynamic>.from(elem);
          final itemUrl = (obj['url'] ??
                  obj['play_url'] ??
                  obj['playUrl'] ??
                  obj['src'] ??
                  '')
              .toString()
              .trim();
          final itemTitle = (obj['title'] ??
                  obj['name'] ??
                  obj['quality'] ??
                  obj['label'] ??
                  '')
              .toString()
              .trim();
          final hMap = _asHeadersMap(obj['headers'] ?? headerAt(i));
          final itemAudio = (obj['audioUrl'] ?? obj['audio_url'] ?? obj['audio'])?.toString().trim();
          if (itemUrl.isNotEmpty) {
            urls.add(itemUrl);
            labels.add(itemTitle.isNotEmpty
                ? itemTitle
                : (i < names.length
                    ? names[i].toString().trim()
                    : '线路${i + 1}'));
            entryHeaders.add(hMap);
            entryAudios.add((itemAudio != null && itemAudio.isNotEmpty) ? itemAudio : audioAt(i));
          }
        } else {
          final itemUrl = elem?.toString().trim() ?? '';
          if (itemUrl.isEmpty) continue;
          final rawName =
              i < names.length ? names[i]?.toString().trim() ?? '' : '';
          urls.add(itemUrl);
          labels.add(rawName.isNotEmpty
              ? rawName
              : (rawUrlValue.length > 1 ? '线路${i + 1}' : fallbackTitle));
          entryHeaders.add(_asHeadersMap(headerAt(i)));
          entryAudios.add(audioAt(i));
        }
      }
    } else {
      final singleUrl = rawUrlValue.toString().trim();
      if (singleUrl.isNotEmpty) {
        final rawName =
            names.isNotEmpty ? names.first?.toString().trim() ?? '' : '';
        urls.add(singleUrl);
        labels.add(rawName.isNotEmpty ? rawName : fallbackTitle);
        entryHeaders.add(_asHeadersMap(headerAt(0)));
        entryAudios.add(audioAt(0));
      }
    }

    final seen = <String>{};
    final result = <HikerPlaybackEntry>[];
    final scriptParser = scriptActionParser ?? ScriptActionParser.parseScriptAction;
    for (int i = 0; i < urls.length; i++) {
      final raw = urls[i].trim();
      if (raw.startsWith('{') || raw.startsWith('[')) {
        for (final child in parsePlaybackPayload(
          raw,
          fallbackTitle: labels[i],
          scriptActionParser: scriptActionParser,
        )) {
          if (seen.add(child.url)) {
            result.add(HikerPlaybackEntry(
              label: child.label,
              url: child.url,
              headers: {...entryHeaders[i], ...child.headers},
              rawUrl: child.rawUrl,
              audioUrl: child.audioUrl ?? entryAudios[i],
              lyric: child.lyric ?? rootLyric,
              subtitles: child.subtitles.isNotEmpty ? child.subtitles : rootSubtitles,
            ));
          }
        }
        continue;
      }
      final source = scriptParser(raw) != null
          ? HikerUrlWithHeaders(
              url: raw,
              headers: entryHeaders[i],
              lyric: rootLyric,
              subtitles: rootSubtitles,
            )
          : extractUrlAndHeaders(raw, initialHeaders: entryHeaders[i]);
      if (source.url.isEmpty || !seen.add(source.url)) continue;
      result.add(HikerPlaybackEntry(
        url: source.url,
        label: labels[i],
        headers: source.headers,
        rawUrl: raw,
        audioUrl: entryAudios[i],
        lyric: source.lyric ?? rootLyric,
        subtitles: source.subtitles.isNotEmpty ? source.subtitles : rootSubtitles,
      ));
    }
    return result;
  }

  /// 剥离海阔修饰符及请求头后缀，返回纯净播放地址与 HTTP Header 映射
  static HikerUrlWithHeaders extractUrlAndHeaders(
    String rawUrl, {
    Map<String, String>? initialHeaders,
  }) {
    final headers = <String, String>{};
    void putHeader(String key, String value) {
      final cleanVal = sanitizeHikerHeaderValue(value);
      if (key.isEmpty || cleanVal.isEmpty) return;
      headers.removeWhere((name, _) => name.toLowerCase() == key.toLowerCase());
      headers[key] = cleanVal;
    }
    initialHeaders?.forEach(putHeader);

    var cleanUrl = rawUrl
        .trim()
        .replaceAll(
          RegExp(
            r'#(?:noLoading|noHistory|noRecordHistory|isVideo=true|isVideo|isM3u8|immersiveTheme|fastPlayMode|threads=\d+)#',
            caseSensitive: false,
          ),
          '',
        )
        .trim()
        .replaceAll(_audioMarker, '');

    if (_audioProtocol.hasMatch(cleanUrl)) {
      final wrapped = cleanUrl.startsWith('hiker://audio?url=')
          ? Uri.tryParse(cleanUrl)?.queryParameters['url']
          : null;
      cleanUrl = wrapped ?? cleanUrl.replaceFirst(_audioProtocol, '');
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

      final atJson = RegExp(r'^@Headers\s*=\s*', caseSensitive: false)
          .firstMatch(rawHeaderPart);
      if (atJson != null) {
        _asHeadersMap(rawHeaderPart.substring(atJson.end)).forEach(putHeader);
        return HikerUrlWithHeaders(url: cleanUrl, headers: headers);
      }

      final innerContent = rawHeaderPart
          .replaceFirst(
              RegExp(r'^[;@]\s*(?:%7B|\{)?', caseSensitive: false), '')
          .replaceFirst(RegExp(r'(?:%7D|\})+\s*$', caseSensitive: false), '')
          .trim();

      Map<String, dynamic>? parsedJson;
      try {
        final jsonCandidate =
            innerContent.startsWith('{') ? innerContent : '{$innerContent}';
        final decoded = jsonDecode(jsonCandidate);
        if (decoded is Map<String, dynamic>) parsedJson = decoded;
      } catch (_) {}

      if (parsedJson != null) {
        parsedJson.forEach((k, v) {
          if (v != null && k.trim().isNotEmpty) {
            putHeader(k.trim(), v.toString().trim());
          }
        });
      } else {
        final delimiter = rawHeaderPart.startsWith('@') &&
                !rawHeaderPart.startsWith('@{')
            ? RegExp(
                r'(?:@|&&?)(?=(?:User-Agent|Referer|Origin|Cookie|Authorization|Accept|Host)\s*[@=])|\r?\n',
                caseSensitive: false)
            : RegExp(
                r'&&(?=[a-zA-Z0-9_-]+\s*[@=:])|&(?=[a-zA-Z0-9_-]+\s*@)|\r?\n');
        for (final pair in innerContent.split(delimiter)) {
          final trimmedPair = pair.trim();
          if (trimmedPair.isEmpty) continue;
          final pMatch = RegExp(
            r'''^["']?([a-zA-Z0-9_-]+)["']?\s*[@=:]\s*["']?([\s\S]*?)["']?$''',
          ).firstMatch(trimmedPair);
          if (pMatch != null) {
            final key = pMatch.group(1)!.trim();
            final val = pMatch.group(2)!.trim();
            if (key.isNotEmpty && val.isNotEmpty) putHeader(key, val);
          }
        }
      }
    } else {
      final fallbackMatch =
          RegExp(r'[;@]\s*(?:%7B|\{)[\s\S]*$', caseSensitive: false)
              .firstMatch(cleanUrl);
      if (fallbackMatch != null) {
        cleanUrl = cleanUrl.substring(0, fallbackMatch.start).trim();
      }
    }

    return HikerUrlWithHeaders(url: cleanUrl, headers: headers);
  }
}
