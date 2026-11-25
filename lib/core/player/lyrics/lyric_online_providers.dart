import 'dart:convert';
import '../../network/http_client.dart';
import 'lyric_matcher_cleaner.dart';
import 'lyric_matcher_models.dart';

/// 在线歌词提供方统一接口
abstract class OnlineLyricProvider {
  String get name;
  String get label;
  Future<List<LyricCandidate>> search(CleanedTrackMeta meta, {int? durationSec, String? album});
}

/// 1. LRCLIB 社区源（支持 ±1s 时长精确探测 + 模糊回退）
class LrclibLyricProvider implements OnlineLyricProvider {
  @override
  String get name => 'lrclib';
  @override
  String get label => 'LRCLIB 社区源';

  @override
  Future<List<LyricCandidate>> search(CleanedTrackMeta meta, {int? durationSec, String? album}) async {
    final candidates = <LyricCandidate>[];
    if (meta.cleanTitle.isEmpty) return candidates;
    final hasArtist = meta.cleanArtist.isNotEmpty && meta.cleanArtist != '未知歌手' && meta.cleanArtist != '本地音频';

    if (durationSec != null && durationSec > 0) {
      for (final d in [durationSec, durationSec - 1, durationSec + 1]) {
        try {
          final uri = Uri.https('lrclib.net', '/api/get', {
            'track_name': meta.cleanTitle,
            'duration': '$d',
            if (hasArtist) 'artist_name': meta.cleanArtist,
            if (album != null && album.isNotEmpty) 'album_name': album,
          });
          final text = await AppHttpClient.instance.fetchText(uri.toString(), timeoutMs: 3000, silent: true);
          if (text.isEmpty) continue;
          final map = jsonDecode(text);
          if (map is Map) {
            final lrc = (map['syncedLyrics'] ?? map['plainLyrics'])?.toString() ?? '';
            if (LyricMatcherScorer.hasActualLyricContent(lrc)) {
              candidates.add(LyricCandidate(
                id: 'lrclib_${map['id']}',
                title: map['trackName']?.toString() ?? meta.cleanTitle,
                artist: map['artistName']?.toString() ?? meta.cleanArtist,
                album: map['albumName']?.toString(),
                durationSec: (map['duration'] is num) ? (map['duration'] as num).round() : null,
                source: name,
                sourceLabel: label,
                lyric: lrc,
                isSynced: map['syncedLyrics'] != null && map['syncedLyrics'].toString().isNotEmpty,
              ));
              if (map['syncedLyrics'] != null) return candidates;
            }
          }
        } catch (_) {}
      }
    }

    try {
      final uri = Uri.https('lrclib.net', '/api/search', hasArtist
          ? {'track_name': meta.cleanTitle, 'artist_name': meta.cleanArtist}
          : {'q': meta.cleanTitle});
      final text = await AppHttpClient.instance.fetchText(uri.toString(), timeoutMs: 3800, silent: true);
      if (text.isEmpty) return candidates;
      final list = jsonDecode(text);
      if (list is List && list.isNotEmpty) {
        final records = list.whereType<Map>().toList();
        if (durationSec != null && durationSec > 0) {
          records.sort((a, b) {
            final da = ((a['duration'] is num ? (a['duration'] as num).round() : 0) - durationSec).abs();
            final db = ((b['duration'] is num ? (b['duration'] as num).round() : 0) - durationSec).abs();
            return da.compareTo(db);
          });
        }
        for (final item in records.take(4)) {
          final lrc = (item['syncedLyrics'] ?? item['plainLyrics'])?.toString() ?? '';
          if (!LyricMatcherScorer.hasActualLyricContent(lrc)) continue;
          candidates.add(LyricCandidate(
            id: 'lrclib_${item['id']}',
            title: item['trackName']?.toString() ?? meta.cleanTitle,
            artist: item['artistName']?.toString() ?? meta.cleanArtist,
            album: item['albumName']?.toString(),
            durationSec: (item['duration'] is num) ? (item['duration'] as num).round() : null,
            source: name,
            sourceLabel: label,
            lyric: lrc,
            isSynced: item['syncedLyrics'] != null && item['syncedLyrics'].toString().isNotEmpty,
          ));
        }
      }
    } catch (_) {}
    return candidates;
  }
}

/// 2. 酷狗高精源（原生支持毫秒级时长匹配 + Base64 UTF-8 解码）
class KugouLyricProvider implements OnlineLyricProvider {
  @override
  String get name => 'kugou';
  @override
  String get label => '酷狗高精源';

  @override
  Future<List<LyricCandidate>> search(CleanedTrackMeta meta, {int? durationSec, String? album}) async {
    final candidates = <LyricCandidate>[];
    final hasArtist = meta.cleanArtist.isNotEmpty && meta.cleanArtist != '未知歌手' && meta.cleanArtist != '本地音频';
    final keyword = hasArtist ? '${meta.cleanArtist} - ${meta.cleanTitle}' : meta.cleanTitle;
    if (keyword.isEmpty) return candidates;

    try {
      final durationMs = (durationSec != null && durationSec > 0) ? durationSec * 1000 : 0;
      final url = 'https://krcs.kugou.com/search?ver=1&man=yes&client=mobi'
          '&keyword=${Uri.encodeQueryComponent(keyword)}'
          '${durationMs > 0 ? '&duration=$durationMs' : ''}&hash=';
      final text = await AppHttpClient.instance.fetchText(url, timeoutMs: 3800, silent: true);
      if (text.isEmpty) return candidates;
      final json = jsonDecode(text);
      if (json is! Map || json['status'] != 200 || json['candidates'] is! List) return candidates;

      final list = (json['candidates'] as List).whereType<Map>().toList();
      if (durationSec != null && durationSec > 0) {
        list.sort((a, b) {
          final da = (((a['duration'] is num ? (a['duration'] as num).toDouble() : 0) / 1000) - durationSec).abs();
          final db = (((b['duration'] is num ? (b['duration'] as num).toDouble() : 0) / 1000) - durationSec).abs();
          return da.compareTo(db);
        });
      }

      for (final item in list.take(3)) {
        try {
          final id = item['id']?.toString() ?? '';
          final key = item['accesskey']?.toString() ?? '';
          if (id.isEmpty || key.isEmpty) continue;
          final dlUrl = 'https://krcs.kugou.com/download?ver=1&client=mobi&id=$id&accesskey=$key&fmt=lrc&charset=utf8';
          final dlText = await AppHttpClient.instance.fetchText(dlUrl, timeoutMs: 3200, silent: true);
          if (dlText.isEmpty) continue;
          final dlJson = jsonDecode(dlText);
          final b64 = dlJson is Map ? dlJson['content']?.toString() ?? '' : '';
          if (b64.isEmpty) continue;
          final lrc = utf8.decode(base64Decode(b64), allowMalformed: true);
          if (!LyricMatcherScorer.hasActualLyricContent(lrc)) continue;
          candidates.add(LyricCandidate(
            id: 'kugou_$id',
            title: item['song']?.toString() ?? meta.cleanTitle,
            artist: item['singer']?.toString() ?? meta.cleanArtist,
            durationSec: (item['duration'] is num) ? ((item['duration'] as num) / 1000).round() : null,
            source: name,
            sourceLabel: label,
            lyric: lrc,
            isSynced: RegExp(r'\[\d{1,}:\d{2}').hasMatch(lrc),
          ));
        } catch (_) {}
      }
    } catch (_) {}
    return candidates;
  }
}

/// 3. 酷我高精源
class KuwoLyricProvider implements OnlineLyricProvider {
  @override
  String get name => 'kuwo';
  @override
  String get label => '酷我高精源';

  static String formatKuwoLrcList(List<dynamic> lrclist) {
    final lines = <String>[];
    for (final raw in lrclist) {
      if (raw is! Map) continue;
      final text = raw['lineLyric']?.toString().trim() ?? '';
      if (text.isEmpty) continue;
      final rawTime = raw['time']?.toString().trim() ?? '0';
      double sec = 0;
      if (rawTime.contains(':')) {
        final parts = rawTime.split(':');
        sec = (double.tryParse(parts[0]) ?? 0) * 60 + (double.tryParse(parts[1]) ?? 0);
      } else {
        sec = double.tryParse(rawTime) ?? 0;
      }
      final totalCs = (sec * 100).round();
      final totalSec = totalCs ~/ 100;
      final m = (totalSec ~/ 60).toString().padLeft(2, '0');
      final s = (totalSec % 60).toString().padLeft(2, '0');
      final cs = (totalCs % 100).toString().padLeft(2, '0');
      lines.add('[$m:$s.$cs] $text');
    }
    return lines.join('\n');
  }

  @override
  Future<List<LyricCandidate>> search(CleanedTrackMeta meta, {int? durationSec, String? album}) async {
    final candidates = <LyricCandidate>[];
    final hasArtist = meta.cleanArtist.isNotEmpty && meta.cleanArtist != '未知歌手' && meta.cleanArtist != '本地音频';
    final keyword = hasArtist ? '${meta.cleanTitle} ${meta.cleanArtist}' : meta.cleanTitle;
    if (keyword.isEmpty) return candidates;

    try {
      final url = 'https://search.kuwo.cn/r.s?all=${Uri.encodeQueryComponent(keyword)}'
          '&ft=music&itemset=web_2013&client=kt&pn=0&rn=10&rformat=json&encoding=utf8';
      final rawText = await AppHttpClient.instance.fetchText(
        url,
        headers: const {'Referer': 'https://kuwo.cn'},
        timeoutMs: 3800,
        silent: true,
      );
      if (rawText.isEmpty) return candidates;
      final parsed = jsonDecode(rawText.replaceAll("'", '"'));
      if (parsed is! Map || parsed['abslist'] is! List) return candidates;
      final list = (parsed['abslist'] as List).whereType<Map>().toList();

      if (durationSec != null && durationSec > 0) {
        list.sort((a, b) {
          final da = ((int.tryParse(a['DURATION']?.toString() ?? '0') ?? 0) - durationSec).abs();
          final db = ((int.tryParse(b['DURATION']?.toString() ?? '0') ?? 0) - durationSec).abs();
          return da.compareTo(db);
        });
      }

      for (final item in list.take(3)) {
        try {
          final rid = (item['MUSICRID']?.toString() ?? '').replaceFirst(RegExp(r'^MUSIC_', caseSensitive: false), '');
          if (rid.isEmpty) continue;
          final lrcUrl = 'https://m.kuwo.cn/newh5/singles/songinfoandlrc?musicId=$rid&httpsStatus=1';
          final lrcText = await AppHttpClient.instance.fetchText(
            lrcUrl,
            headers: const {'Referer': 'https://m.kuwo.cn'},
            timeoutMs: 3200,
            silent: true,
          );
          if (lrcText.isEmpty) continue;
          final lrcJson = jsonDecode(lrcText);
          final lrcData = lrcJson is Map ? lrcJson['data'] : null;
          final lrclist = lrcData is Map ? lrcData['lrclist'] : null;
          if (lrclist is! List || lrclist.isEmpty) continue;
          final formatted = formatKuwoLrcList(lrclist);
          if (!LyricMatcherScorer.hasActualLyricContent(formatted)) continue;
          final dur = int.tryParse(item['DURATION']?.toString() ?? '');
          candidates.add(LyricCandidate(
            id: 'kuwo_$rid',
            title: item['SONGNAME']?.toString() ?? meta.cleanTitle,
            artist: item['ARTIST']?.toString() ?? meta.cleanArtist,
            album: item['ALBUM']?.toString(),
            durationSec: (dur != null && dur > 0) ? dur : null,
            source: name,
            sourceLabel: label,
            lyric: formatted,
            isSynced: true,
          ));
        } catch (_) {}
      }
    } catch (_) {}
    return candidates;
  }
}

/// 4. 网易云音乐源
class NeteaseLyricProvider implements OnlineLyricProvider {
  @override
  String get name => 'netease';
  @override
  String get label => '网易云音乐';

  @override
  Future<List<LyricCandidate>> search(CleanedTrackMeta meta, {int? durationSec, String? album}) async {
    final candidates = <LyricCandidate>[];
    final hasArtist = meta.cleanArtist.isNotEmpty && meta.cleanArtist != '未知歌手' && meta.cleanArtist != '本地音频';
    final keyword = hasArtist ? '${meta.cleanTitle} ${meta.cleanArtist}' : meta.cleanTitle;
    if (keyword.isEmpty) return candidates;

    try {
      final url = 'https://music.163.com/api/search/get/web?s=${Uri.encodeQueryComponent(keyword)}&type=1&offset=0&total=true&limit=10';
      final text = await AppHttpClient.instance.fetchText(
        url,
        headers: const {'Referer': 'https://music.163.com'},
        timeoutMs: 3800,
        silent: true,
      );
      if (text.isEmpty) return candidates;
      final json = jsonDecode(text);
      final resultMap = json is Map ? json['result'] : null;
      final songsRaw = resultMap is Map ? resultMap['songs'] : null;
      if (songsRaw is! List || songsRaw.isEmpty) return candidates;
      final songs = songsRaw.whereType<Map>().toList();

      if (durationSec != null && durationSec > 0) {
        songs.sort((a, b) {
          final da = (((a['duration'] is num ? (a['duration'] as num).toDouble() : 0) / 1000) - durationSec).abs();
          final db = (((b['duration'] is num ? (b['duration'] as num).toDouble() : 0) / 1000) - durationSec).abs();
          return da.compareTo(db);
        });
      }

      for (final s in songs.take(3)) {
        try {
          final id = s['id'];
          if (id == null) continue;
          final lrcUrl = 'https://music.163.com/api/song/lyric?os=pc&id=$id&lv=-1&kv=-1&tv=-1';
          final lrcText = await AppHttpClient.instance.fetchText(
            lrcUrl,
            headers: const {'Referer': 'https://music.163.com'},
            timeoutMs: 3200,
            silent: true,
          );
          if (lrcText.isEmpty) continue;
          final lrcJson = jsonDecode(lrcText);
          final lrcNode = lrcJson is Map ? lrcJson['lrc'] : null;
          final rawLrc = lrcNode is Map ? (lrcNode['lyric']?.toString() ?? '') : '';
          if (rawLrc.contains('纯音乐，请欣赏') || !LyricMatcherScorer.hasActualLyricContent(rawLrc)) continue;
          final artists = s['artists'] is List
              ? (s['artists'] as List).whereType<Map>().map((a) => a['name']?.toString() ?? '').where((e) => e.isNotEmpty).join('/')
              : meta.cleanArtist;
          candidates.add(LyricCandidate(
            id: 'netease_$id',
            title: s['name']?.toString() ?? meta.cleanTitle,
            artist: artists.isNotEmpty ? artists : meta.cleanArtist,
            album: s['album'] is Map ? s['album']['name']?.toString() : null,
            durationSec: (s['duration'] is num) ? ((s['duration'] as num) / 1000).round() : null,
            source: name,
            sourceLabel: label,
            lyric: rawLrc,
            isSynced: RegExp(r'\[\d{1,}:\d{2}').hasMatch(rawLrc),
          ));
        } catch (_) {}
      }
    } catch (_) {}
    return candidates;
  }
}

/// 5. QQ音乐源
class QqLyricProvider implements OnlineLyricProvider {
  @override
  String get name => 'qq';
  @override
  String get label => 'QQ音乐';

  @override
  Future<List<LyricCandidate>> search(CleanedTrackMeta meta, {int? durationSec, String? album}) async {
    final candidates = <LyricCandidate>[];
    final hasArtist = meta.cleanArtist.isNotEmpty && meta.cleanArtist != '未知歌手' && meta.cleanArtist != '本地音频';
    final keyword = hasArtist ? '${meta.cleanTitle} ${meta.cleanArtist}' : meta.cleanTitle;
    if (keyword.isEmpty) return candidates;

    try {
      final url = 'https://c.y.qq.com/soso/fcgi-bin/client_search_cp?p=1&n=4&w=${Uri.encodeQueryComponent(keyword)}&format=json';
      final text = await AppHttpClient.instance.fetchText(
        url,
        headers: const {'Referer': 'https://y.qq.com'},
        timeoutMs: 3800,
        silent: true,
      );
      if (text.isEmpty) return candidates;
      final json = jsonDecode(text);
      final dataNode = json is Map ? json['data'] : null;
      final songNode = dataNode is Map ? dataNode['song'] : null;
      final list = songNode is Map ? songNode['list'] : null;
      if (list is! List || list.isEmpty) return candidates;

      for (final item in list.whereType<Map>().take(2)) {
        try {
          final mid = item['songmid']?.toString() ?? '';
          if (mid.isEmpty) continue;
          final lrcUrl = 'https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=$mid&format=json&nobase64=1';
          final raw = await AppHttpClient.instance.fetchText(
            lrcUrl,
            headers: const {'Referer': 'https://y.qq.com'},
            timeoutMs: 3200,
            silent: true,
          );
          final jsonMatch = RegExp(r'\{[\s\S]*\}').firstMatch(raw);
          if (jsonMatch == null) continue;
          final parsed = jsonDecode(jsonMatch.group(0)!);
          final lrc = parsed is Map ? parsed['lyric']?.toString() ?? '' : '';
          if (!LyricMatcherScorer.hasActualLyricContent(lrc)) continue;
          final singers = item['singer'] is List
              ? (item['singer'] as List).whereType<Map>().map((s) => s['name']?.toString() ?? '').where((e) => e.isNotEmpty).join('/')
              : meta.cleanArtist;
          candidates.add(LyricCandidate(
            id: 'qq_$mid',
            title: item['songname']?.toString() ?? meta.cleanTitle,
            artist: singers.isNotEmpty ? singers : meta.cleanArtist,
            album: item['albumname']?.toString(),
            durationSec: (item['interval'] is num) ? (item['interval'] as num).toInt() : null,
            source: name,
            sourceLabel: label,
            lyric: lrc,
            isSynced: RegExp(r'\[\d{1,}:\d{2}').hasMatch(lrc),
          ));
        } catch (_) {}
      }
    } catch (_) {}
    return candidates;
  }
}
