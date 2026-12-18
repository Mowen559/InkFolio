import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import '../engine/html_parser.dart';
import '../toolkits/netdisk_tvbox_extend_helper.dart';

class DslExpressionAndExtractors {
  static final RegExp _exactExpr = RegExp(r'^\$\{([^}]+)\}$');
  static final RegExp _inlineExpr = RegExp(r'\$\{([^}]+)\}');

  static dynamic readPath(dynamic source, String rawPath) {
    if (source == null || rawPath.trim().isEmpty) return null;
    final clean = rawPath
        .trim()
        .replaceAllMapped(RegExp(r'\[(\d+)\]'), (m) => '.${m.group(1)}')
        .replaceFirst(RegExp(r'^\$\.?'), '');
    if (clean.isEmpty) return source;
    dynamic cur = source;
    for (final seg in clean.split('.').where((s) => s.isNotEmpty)) {
      if (cur is Map) {
        cur = cur[seg];
      } else if (cur is List) {
        final idx = int.tryParse(seg);
        if (idx == null || idx < 0 || idx >= cur.length) return null;
        cur = cur[idx];
      } else {
        return null;
      }
    }
    return cur;
  }

  static dynamic _evalExpr(String rawExpr, Map<String, dynamic> context) {
    if (!rawExpr.contains('|')) return readPath(context, rawExpr);
    final (candidates, pipes) = parseFallbackAndPipes(rawExpr);
    dynamic val;
    for (final c in candidates) {
      dynamic v;
      try { v = jsonDecode(c); } catch (_) { v = readPath(context, c); }
      if (v != null && '$v'.isNotEmpty) {
        val = v;
        break;
      }
      val ??= v;
    }
    for (final p in pipes) {
      val = applyPipe(val, p);
    }
    return val;
  }

  static dynamic evaluate(dynamic template, Map<String, dynamic> context) {
    if (template is List) {
      return template.map((e) => evaluate(e, context)).toList();
    }
    if (template is Map) {
      return template.map((k, v) => MapEntry(k.toString(), evaluate(v, context)));
    }
    if (template is! String) return template;

    final exact = _exactExpr.firstMatch(template);
    if (exact != null) {
      return _evalExpr(exact.group(1)!, context);
    }
    return template.replaceAllMapped(_inlineExpr, (m) {
      final val = _evalExpr(m.group(1)!, context);
      return val == null ? '' : val.toString();
    });
  }

  static (List<String>, List<String>) parseFallbackAndPipes(String expr) {
    const token = '\u0000OR\u0000';
    final protected = expr.replaceAll('||', token);
    final segments = protected.split('|').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return (const [], const []);
    final candidates = segments.first.split(token).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    return (candidates, segments.sublist(1));
  }

  static String encodeSafeHttpUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return '';
    try {
      return Uri.encodeFull(Uri.decodeFull(trimmed));
    } catch (_) {
      return Uri.encodeFull(trimmed);
    }
  }

  static dynamic applyPipe(dynamic value, String pipeExpr, {String baseUrl = ''}) {
    final p = pipeExpr.trim();
    if (p == 'trim') return value?.toString().trim() ?? '';
    if (p == 'toNumber') return double.tryParse(value?.toString() ?? '') ?? 0;
    if (p == 'urlEncode' || p == 'urlencode') return Uri.encodeComponent(value?.toString() ?? '');
    if (p == 'resolveUrl') return HikerHtmlParser.resolveUrl(value?.toString() ?? '', baseUrl);
    final resolveMatch = RegExp(r'''^resolveUrl\(\s*['"](.+?)['"]\s*\)$''').firstMatch(p);
    if (resolveMatch != null) {
      final raw = value?.toString().trim() ?? '';
      return raw.isEmpty ? '' : HikerHtmlParser.resolveUrl(raw, resolveMatch.group(1)!);
    }
    final regMatch = RegExp(r'''^regex\(\s*['"](.+?)['"](?:\s*,\s*(\d+))?\s*\)$''').firstMatch(p);
    if (regMatch != null) {
      final grp = int.tryParse(regMatch.group(2) ?? '1') ?? 1;
      final m = RegExp(regMatch.group(1)!).firstMatch(value?.toString() ?? '');
      if (m == null) return '';
      return grp <= m.groupCount ? (m.group(grp) ?? '') : (m.group(0) ?? '');
    }
    final defMatch = RegExp(r'''^default\(\s*['"](.*?)['"]\s*\)$''').firstMatch(p);
    if (defMatch != null) {
      return (value == null || value.toString().isEmpty) ? defMatch.group(1) : value;
    }
    return value;
  }

  static dynamic runJsonExtract(dynamic inputData, Map<String, dynamic> step, {String baseUrl = ''}) {
    dynamic payload = inputData;
    if (payload is String && payload.trim().isNotEmpty) {
      try {
        payload = jsonDecode(payload);
      } catch (_) {
        return const [];
      }
    } else if (payload is Map && payload.containsKey('cookies') && payload['data'] is String) {
      final rawInner = (payload['data'] as String).trim();
      if (rawInner.startsWith('{') || rawInner.startsWith('[')) {
        try {
          payload = Map<String, dynamic>.from(payload)..['data'] = jsonDecode(rawInner);
        } catch (_) {}
      }
    }
    final rootExpr = (step['root']?.toString() ?? r'$').replaceFirst(RegExp(r'^\$\.?'), '').replaceFirst(RegExp(r'\[\*\]$'), '');
    final selected = rootExpr.isEmpty ? payload : readPath(payload, rootExpr);
    final fields = step['fields'] is Map ? Map<String, dynamic>.from(step['fields']) : null;
    final effectiveBase = step['baseUrl']?.toString() ?? baseUrl;

    Map<String, dynamic> mapRecord(Map<String, dynamic> rec) {
      if (fields == null) return rec;
      final out = <String, dynamic>{};
      fields.forEach((slot, rawRule) {
        final (cands, pipes) = parseFallbackAndPipes(rawRule.toString());
        dynamic val;
        for (final c in cands) {
          final v = readPath(rec, c);
          if (v != null && v.toString().isNotEmpty) {
            val = v;
            break;
          }
        }
        for (final pipe in pipes) {
          val = applyPipe(val, pipe, baseUrl: effectiveBase);
        }
        if (val != null) out[slot] = val;
      });
      return out;
    }

    if (step['single'] == true) {
      final target = selected is List ? (selected.isNotEmpty ? selected.first : null) : selected;
      return target is Map ? mapRecord(Map<String, dynamic>.from(target)) : <String, dynamic>{};
    }
    final list = selected is List ? selected : (selected != null ? [selected] : const []);
    return list.whereType<Map>().map((e) => mapRecord(Map<String, dynamic>.from(e))).toList();
  }

  static dynamic runHtmlExtract(String html, Map<String, dynamic> step, {String baseUrl = ''}) {
    final doc = html_parser.parse(html);
    final effectiveBase = step['baseUrl']?.toString() ?? baseUrl;
    final fields = step['fields'] is Map ? Map<String, dynamic>.from(step['fields']) : const <String, dynamic>{};

    String extractSingle(dom.Element scope, String cand) {
      final at = cand.lastIndexOf('@');
      final sel = at != -1 ? cand.substring(0, at).trim() : cand.trim();
      final attr = at != -1 ? cand.substring(at + 1).trim() : 'text';
      final el = sel.isEmpty ? scope : scope.querySelector(sel);
      if (el == null) return '';
      if (attr == 'text' || attr == 'Text') return el.text;
      if (attr == 'html' || attr == 'Html') return el.innerHtml;
      return el.attributes[attr] ?? '';
    }

    Map<String, dynamic> mapElement(dom.Element scope) {
      final item = <String, dynamic>{};
      fields.forEach((slot, rawRule) {
        final (cands, pipes) = parseFallbackAndPipes(rawRule.toString());
        dynamic val = '';
        for (final c in cands) {
          final extracted = extractSingle(scope, c);
          if (extracted.trim().isNotEmpty) {
            val = extracted;
            break;
          }
        }
        for (final pipe in pipes) {
          val = applyPipe(val, pipe, baseUrl: effectiveBase);
        }
        item[slot] = val;
      });
      return item;
    }

    final listSel = step['list']?.toString() ?? '';
    if (step['single'] == true || listSel.isEmpty) {
      return doc.body != null ? mapElement(doc.body!) : <String, dynamic>{};
    }
    return doc.querySelectorAll(listSel).map(mapElement).toList();
  }

  static String _normalizeEpisodeKey(String name, int index, int totalInLine) {
    final raw = name.trim();
    final suffixMatch = RegExp(r'(衍生|加更|花絮|先导|彩蛋|纯享|特辑|番外|上篇|下篇|中篇|上集|下集|[上下中])$').firstMatch(raw);
    final suffix = suffixMatch != null ? '_${suffixMatch.group(1)!.replaceAll(RegExp(r"[篇集]$"), "")}' : '';
    final dateMatch = RegExp(r'(20\d{2})\D?(0?\d|1[0-2])\D?([0-2]?\d|3[01])').firstMatch(raw);
    if (dateMatch != null) {
      final y = dateMatch.group(1)!;
      final m = (int.tryParse(dateMatch.group(2)!) ?? 1).toString().padLeft(2, '0');
      final d = (int.tryParse(dateMatch.group(3)!) ?? 1).toString().padLeft(2, '0');
      return 'date_$y$m$d$suffix';
    }
    final nums = RegExp(r'\d+').allMatches(raw).map((m) => m.group(0)!).toList();
    if (nums.isNotEmpty) {
      if (totalInLine == 1 && RegExp(r'^(1080|720|480|2160|4)$').hasMatch(nums.first)) {
        return 'movie_single';
      }
      return 'num_${nums.map((n) => int.tryParse(n) ?? 0).join('_')}$suffix';
    }
    if (totalInLine == 1) return 'movie_single';
    final cleaned = raw.toLowerCase().replaceAll(RegExp(r'[\s·_\-()（）【】\[\]]+'), '');
    return cleaned.isNotEmpty ? cleaned : 'idx_$index';
  }

  static List<Map<String, dynamic>> mergePlaylistsToUnified(List<Map<String, dynamic>> playlists) {
    final valid = playlists.where((pl) => pl['episodes'] is List && (pl['episodes'] as List).isNotEmpty).toList();
    if (valid.isEmpty) return const [];

    final indexed = List.generate(valid.length, (i) => (idx: i, pl: valid[i], tier: NetdiskTvboxExtendHelper.authPriorityTierForPlaylist(valid[i])))
      ..sort((a, b) {
        final tierCmp = b.tier.compareTo(a.tier);
        if (tierCmp != 0) return tierCmp;
        final lenCmp = (b.pl['episodes'] as List).length.compareTo((a.pl['episodes'] as List).length);
        return lenCmp != 0 ? lenCmp : a.idx.compareTo(b.idx);
      });
    final epMap = <String, Map<String, dynamic>>{};
    final epCandidates = <String, List<({String url, String flag, bool unauth, String? provider})>>{};
    final epOrder = <String>[];

    for (final entry in indexed) {
      final pl = entry.pl;
      final plFlag = pl['sourceName']?.toString().trim() ?? '';
      final eps = (pl['episodes'] as List).whereType<Map>().toList();
      for (var i = 0; i < eps.length; i++) {
        final ep = eps[i];
        final url = ep['url']?.toString().trim() ?? '';
        if (url.isEmpty) continue;
        final epFlag = ep['flag']?.toString().trim() ?? plFlag;
        final epName = ep['name']?.toString().trim() ?? '第 ${i + 1} 集';
        final key = _normalizeEpisodeKey(epName, i, eps.length);
        final extraUrls = (ep['urls'] is List)
            ? (ep['urls'] as List).map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList()
            : const <String>[];
        if (!epMap.containsKey(key)) {
          epMap[key] = {
            'id': 'u_${epOrder.length}',
            'name': epName,
            'url': url,
            'urls': <String>[],
            'urlFlags': <String, String>{},
            if (epFlag.isNotEmpty) 'flag': epFlag,
          };
          epCandidates[key] = [];
          epOrder.add(key);
        }
        final list = epCandidates[key]!;
        for (final candidate in [url, ...extraUrls]) {
          if (list.any((c) => c.url == candidate)) continue;
          final prov = NetdiskTvboxExtendHelper.inferLineNetdiskProvider(label: epFlag, url: candidate);
          final isUnauth = NetdiskTvboxExtendHelper.isExplicitlyUnauthenticatedProvider(prov);
          list.add((url: candidate, flag: epFlag, unauth: isUnauth, provider: prov));
        }
      }
    }

    for (final key in epOrder) {
      final target = epMap[key]!;
      final all = epCandidates[key]!;
      final usable = all.where((c) => !c.unauth).toList();
      final chosen = usable.isNotEmpty ? usable : all;
      final urls = target['urls'] as List<String>;
      final urlFlags = target['urlFlags'] as Map<String, String>;
      for (final c in chosen) {
        urls.add(c.url);
        if (c.flag.isNotEmpty && !urlFlags.containsKey(c.url)) {
          urlFlags[c.url] = c.flag;
        }
      }
      if (chosen.isNotEmpty) {
        target['url'] = chosen.first.url;
        if (chosen.first.flag.isNotEmpty) {
          target['flag'] = chosen.first.flag;
        } else {
          target.remove('flag');
        }
      }
      if (usable.isEmpty) {
        final unauthProvs = all.map((c) => c.provider).whereType<String>().toSet().toList();
        if (unauthProvs.isNotEmpty) target['unauthenticatedProviders'] = unauthProvs;
      }
    }

    if (epOrder.isEmpty) return const [];
    return [
      {
        'sourceId': 'unified',
        'sourceName': '高清直连',
        'unified': true,
        'episodes': [for (final k in epOrder) epMap[k]!],
      },
    ];
  }

  static Map<String, dynamic> runParsePlaylists(Map<String, dynamic> data, Map<String, dynamic> step) {
    final fromField = step['fromField']?.toString() ?? 'playFrom';
    final urlField = step['urlField']?.toString() ?? 'playUrl';
    final gDelim = step['groupDelimiter']?.toString() ?? r'$$$';
    final eDelim = step['episodeDelimiter']?.toString() ?? '#';
    final kvDelim = step['kvDelimiter']?.toString() ?? r'$';

    final rawUrls = data[urlField]?.toString() ?? '';
    if (rawUrls.trim().isEmpty) return data;
    final rawFrom = data[fromField]?.toString() ?? '';
    final names = rawFrom.isEmpty
        ? ['默认线路']
        : rawFrom.split(gDelim).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    final groups = rawUrls.split(gDelim);

    var playlists = <Map<String, dynamic>>[];
    for (var i = 0; i < groups.length; i++) {
      final lineName = i < names.length ? names[i] : '线路 ${i + 1}';
      final eps = <Map<String, dynamic>>[];
      final tokens = groups[i].split(eDelim).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
      for (var j = 0; j < tokens.length; j++) {
        final t = tokens[j];
        final idx = t.indexOf(kvDelim);
        final name = idx != -1 ? t.substring(0, idx).trim() : '第 ${j + 1} 集';
        final url = idx != -1 ? t.substring(idx + kvDelim.length).trim() : t;
        if (url.isNotEmpty) {
          eps.add({'id': '${i}_$j', 'name': name, 'url': url, 'flag': lineName});
        }
      }
      if (eps.isNotEmpty) {
        playlists.add({
          'sourceId': 'line_$i',
          'sourceName': lineName,
          'episodes': eps,
        });
      }
    }

    bool isDirectLine(Map<String, dynamic> pl) {
      final nameHit = RegExp(r'm3u8|mp4|flv|hls', caseSensitive: false).hasMatch(pl['sourceName']?.toString() ?? '');
      final eps = pl['episodes'] as List?;
      final firstUrl = (eps != null && eps.isNotEmpty && eps.first is Map) ? (eps.first['url']?.toString() ?? '') : '';
      final urlHit = RegExp(r'\.(m3u8|mp4|flv|mpd)(\?|#|$)', caseSensitive: false).hasMatch(firstUrl);
      return nameHit || urlHit;
    }

    if (step['preferDirectStream'] != false && playlists.length > 1) {
      playlists.sort((a, b) => (isDirectLine(b) ? 1 : 0).compareTo(isDirectLine(a) ? 1 : 0));
    }
    if (step['onlyDirectStream'] == true) {
      final directOnly = playlists.where(isDirectLine).toList();
      if (directOnly.isNotEmpty) playlists = directOnly;
    }
    if (step['mergeUnified'] == true && playlists.isNotEmpty) {
      playlists = mergePlaylistsToUnified(playlists);
    }
    return {...data, 'playlists': playlists};
  }

  static dynamic runCryptoStep(dynamic inputData, Map<String, dynamic> step) {
    final op = step['op']?.toString() ?? '';
    final field = step['inputField']?.toString().trim() ?? '';
    final effective = (field.isNotEmpty && inputData is Map) ? inputData[field] : inputData;
    final raw = effective is String ? effective : jsonEncode(effective ?? '');
    if (op == 'md5') return md5.convert(utf8.encode(raw)).toString();
    if (op == 'sha256') return sha256.convert(utf8.encode(raw)).toString();
    if (op == 'hmac') {
      final h = Hmac(sha256, utf8.encode(step['key']?.toString() ?? ''));
      return h.convert(utf8.encode(raw)).toString();
    }
    if (op == 'base64') {
      return step['direction'] == 'decode'
          ? utf8.decode(base64.decode(raw.trim()))
          : base64.encode(utf8.encode(raw));
    }
    if (op == 'aesEncrypt' || op == 'aesDecrypt') {
      Uint8List padKey(String s, int len) {
        final bytes = utf8.encode(s);
        final out = Uint8List(len);
        for (var i = 0; i < len && i < bytes.length; i++) {
          out[i] = bytes[i];
        }
        return out;
      }

      Uint8List decodeHex(String hex) {
        final clean = hex.replaceAll(RegExp(r'\s+'), '');
        final out = Uint8List(clean.length ~/ 2);
        for (var i = 0; i < out.length; i++) {
          out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
        }
        return out;
      }

      final keyLen = (int.tryParse(step['keyBits']?.toString() ?? '128') ?? 128) == 256 ? 32 : 16;
      final key = enc.Key(padKey(step['key']?.toString() ?? '', keyLen));
      final iv = enc.IV(padKey(step['iv']?.toString() ?? '', 16));
      final mode = (step['mode']?.toString().toUpperCase() == 'ECB') ? enc.AESMode.ecb : enc.AESMode.cbc;
      final aes = enc.Encrypter(enc.AES(key, mode: mode));
      if (op == 'aesEncrypt') {
        return aes.encrypt(raw, iv: iv).base64;
      } else {
        final inEnc = '${step['inputEncoding'] ?? 'base64'}'.trim().toLowerCase();
        if (inEnc == 'hex') {
          return aes.decrypt(enc.Encrypted(decodeHex(raw.trim())), iv: iv);
        }
        return aes.decrypt64(raw.trim(), iv: iv);
      }
    }
    return inputData;
  }
}
