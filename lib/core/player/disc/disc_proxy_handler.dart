import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import '../streaming/chunk_lru_cache.dart';
import '../streaming/http_range_responder.dart';
import '../streaming/range_byte_source.dart';
import 'bdmv_mpls_parser.dart';
import 'disc_media_stream.dart';
import 'disc_models.dart';
import 'udf_iso_reader.dart';

class DiscSession {
  final String sessionId;
  final DiscKind kind;
  final List<DiscTitle> titles;
  final List<RangeByteSource> _ownedSources;

  DiscSession({
    required this.sessionId,
    required this.kind,
    required this.titles,
    required List<RangeByteSource> ownedSources,
  }) : _ownedSources = ownedSources;

  Future<void> dispose() async {
    for (final s in _ownedSources) {
      await s.close().catchError((_) {});
    }
  }
}

/// 在线/本地 ISO、BDMV、VIDEO_TS 虚拟盘片流代理管理器
class DiscProxyHandler {
  DiscProxyHandler._();

  static const int _maxSessions = 6;
  static final ChunkLruCache _discBlockCache = ChunkLruCache(maxTotalBytes: 24 * 1024 * 1024);
  static final LinkedHashMap<String, DiscSession> _sessions = LinkedHashMap();

  static Future<DiscSession> openTarget(
    String target, {
    HttpClient? httpClient,
    Map<String, String> headers = const {},
  }) async {
    final trimmed = target.trim();
    final sessionId = md5.convert(utf8.encode(trimmed)).toString().substring(0, 16);
    final cached = _sessions.remove(sessionId);
    if (cached != null) {
      _sessions[sessionId] = cached;
      return cached;
    }

    final uri = Uri.tryParse(trimmed);
    DiscSession session;
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      final client = httpClient ?? HttpClient();
      final httpSrc = await HttpRangeByteSource.open(uri: uri, client: client, headers: headers);
      final cachedSrc = CachedChunkByteSource(
        inner: httpSrc,
        cache: _discBlockCache,
        cacheNamespace: 'disc:$sessionId',
        chunkSize: 256 * 1024,
      );
      session = await _openIsoSource(sessionId, cachedSrc);
    } else if (await Directory(trimmed).exists()) {
      session = await _openLocalDirectory(sessionId, trimmed);
    } else {
      final fileSrc = await FileRangeByteSource.open(trimmed);
      final cachedSrc = CachedChunkByteSource(
        inner: fileSrc,
        cache: _discBlockCache,
        cacheNamespace: 'disc:$sessionId',
        chunkSize: 256 * 1024,
      );
      session = await _openIsoSource(sessionId, cachedSrc);
    }

    _sessions[sessionId] = session;
    while (_sessions.length > _maxSessions) {
      final oldKey = _sessions.keys.first;
      final old = _sessions.remove(oldKey);
      if (old != null) unawaited(old.dispose());
    }
    return session;
  }

  static Future<DiscSession> _openIsoSource(String sessionId, RangeByteSource source) async {
    final files = await UdfIsoReader.listFiles(source);
    final byLowerPath = {for (final f in files) f.path.toLowerCase(): f};

    // 1. 优先识别 BDMV
    final mplsFiles = files.where((f) => f.path.toLowerCase().contains('bdmv/playlist/') && f.path.toLowerCase().endsWith('.mpls')).toList();
    if (mplsFiles.isNotEmpty) {
      final titles = <DiscTitle>[];
      for (final mf in mplsFiles) {
        final raw = await UdfIsoReader.readVirtualFile(source, mf, maxBytes: 1024 * 1024);
        final parsed = BdmvMplsParser.parseMpls(raw);
        if (parsed == null) continue;
        final clips = <DiscClipRange>[];
        for (final cid in parsed.clipIds) {
          final streamFile = byLowerPath.values.cast<DiscVirtualFile?>().firstWhere(
                (f) => f!.path.toLowerCase().endsWith('bdmv/stream/${cid.toLowerCase()}.m2ts'),
                orElse: () => null,
              );
          if (streamFile != null) {
            clips.add(DiscClipRange(
              source: source,
              sourceOffset: streamFile.offset,
              sourceLength: streamFile.length,
              isM2ts192: true,
            ));
          }
        }
        if (clips.isEmpty) continue;
        titles.add(DiscTitle(
          id: p.basenameWithoutExtension(mf.path),
          name: 'Title ${p.basenameWithoutExtension(mf.path)}',
          durationSeconds: parsed.durationSeconds,
          clips: clips,
          audioLanguages: parsed.audioLanguages,
          subtitleLanguages: parsed.subtitleLanguages,
        ));
      }
      return DiscSession(
        sessionId: sessionId,
        kind: DiscKind.bdmv,
        titles: BdmvMplsParser.sortTitlesByFeaturePriority(titles),
        ownedSources: [source],
      );
    }

    // 2. DVD VIDEO_TS
    final vobGroups = <String, List<DiscVirtualFile>>{};
    for (final f in files) {
      final m = RegExp(r'video_ts/vts_(\d\d)_([1-9])\.vob$', caseSensitive: false).firstMatch(f.path);
      if (m != null) vobGroups.putIfAbsent(m.group(1)!, () => []).add(f);
    }
    final dvdTitles = <DiscTitle>[];
    for (final entry in vobGroups.entries) {
      entry.value.sort((a, b) => a.path.compareTo(b.path));
      final ifo = byLowerPath.values.cast<DiscVirtualFile?>().firstWhere(
            (f) => f!.path.toLowerCase().endsWith('video_ts/vts_${entry.key}_0.ifo'),
            orElse: () => null,
          );
      double dur = 0;
      if (ifo != null) {
        dur = BdmvMplsParser.parseDvdIfoDurationSeconds(await UdfIsoReader.readVirtualFile(source, ifo, maxBytes: 512 * 1024));
      }
      dvdTitles.add(DiscTitle(
        id: 'VTS_${entry.key}',
        name: 'DVD Title ${entry.key}',
        durationSeconds: dur,
        clips: [
          for (final vf in entry.value)
            DiscClipRange(source: source, sourceOffset: vf.offset, sourceLength: vf.length, isM2ts192: false),
        ],
      ));
    }
    return DiscSession(
      sessionId: sessionId,
      kind: DiscKind.dvd,
      titles: BdmvMplsParser.sortTitlesByFeaturePriority(dvdTitles),
      ownedSources: [source],
    );
  }

  static Future<DiscSession> _openLocalDirectory(String sessionId, String dirPath) async {
    final owned = <RangeByteSource>[];
    final titles = <DiscTitle>[];
    final root = Directory(dirPath);
    final all = await root.list(recursive: true, followLinks: false).where((e) => e is File).cast<File>().toList();
    final mpls = all.where((f) => p.extension(f.path).toLowerCase() == '.mpls').toList();

    for (final mf in mpls) {
      final parsed = BdmvMplsParser.parseMpls(await mf.readAsBytes());
      if (parsed == null) continue;
      final clips = <DiscClipRange>[];
      for (final cid in parsed.clipIds) {
        final m2ts = all.cast<File?>().firstWhere(
              (f) => p.basenameWithoutExtension(f!.path).toLowerCase() == cid.toLowerCase() &&
                  p.extension(f.path).toLowerCase() == '.m2ts',
              orElse: () => null,
            );
        if (m2ts != null) {
          final src = await FileRangeByteSource.open(m2ts.path);
          owned.add(src);
          clips.add(DiscClipRange(source: src, sourceOffset: 0, sourceLength: src.totalLength, isM2ts192: true));
        }
      }
      if (clips.isNotEmpty) {
        titles.add(DiscTitle(
          id: p.basenameWithoutExtension(mf.path),
          name: 'Title ${p.basenameWithoutExtension(mf.path)}',
          durationSeconds: parsed.durationSeconds,
          clips: clips,
          audioLanguages: parsed.audioLanguages,
          subtitleLanguages: parsed.subtitleLanguages,
        ));
      }
    }
    return DiscSession(
      sessionId: sessionId,
      kind: DiscKind.bdmv,
      titles: BdmvMplsParser.sortTitlesByFeaturePriority(titles),
      ownedSources: owned,
    );
  }

  static Future<bool> tryHandle(HttpRequest request, int proxyPort) async {
    final path = request.uri.path;
    if (!path.startsWith('/disc/')) return false;
    final parts = path.substring('/disc/'.length).split('/');
    if (parts.length < 2) return false;
    final sessionId = parts[0];
    final session = _sessions[sessionId];
    if (session == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return true;
    }

    if (parts.length == 2 && parts[1] == 'titles') {
      final body = jsonEncode({
        'sessionId': session.sessionId,
        'kind': session.kind.name,
        'titles': [
          for (var i = 0; i < session.titles.length; i++)
            session.titles[i].toJson(streamUrl: 'http://127.0.0.1:$proxyPort/disc/$sessionId/title/$i.ts'),
        ],
      });
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      request.response.write(body);
      await request.response.close();
      return true;
    }

    if (parts.length == 3 && parts[1] == 'title') {
      final idxStr = parts[2].replaceAll('.ts', '');
      final idx = int.tryParse(idxStr);
      if (idx == null || idx < 0 || idx >= session.titles.length) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return true;
      }
      await HttpRangeResponder.serve(request, DiscTitleMediaStream(session.titles[idx]));
      return true;
    }
    return false;
  }

  static Future<void> clearSessions() async {
    final all = _sessions.values.toList();
    _sessions.clear();
    _discBlockCache.clear();
    for (final s in all) {
      await s.dispose();
    }
  }
}
