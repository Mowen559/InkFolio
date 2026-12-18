import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'video_thumbnail_cue.dart';
import 'video_thumbnail_frame_generator.dart';

typedef VideoThumbnailDirectoryProvider = Future<Directory> Function();

/// Loads declared thumbnail tracks and stores their assets in a bounded cache.
class VideoThumbnailTrackService {
  final Dio _dio;
  final VideoThumbnailDirectoryProvider _directoryProvider;
  final DateTime Function() _now;

  static const maxTrackBytes = 1024 * 1024;
  static const maxImageBytes = 4 * 1024 * 1024;
  static const maxCacheBytes = 64 * 1024 * 1024;
  static const cacheTtl = Duration(days: 7);

  VideoThumbnailTrackService({
    Dio? dio,
    VideoThumbnailDirectoryProvider? directoryProvider,
    DateTime Function()? now,
  })  : _dio = dio ?? Dio(),
        _directoryProvider = directoryProvider ?? _defaultDirectory,
        _now = now ?? DateTime.now;

  static Future<Directory> _defaultDirectory() async => Directory(
      p.join((await getTemporaryDirectory()).path, 'seek-thumbnails'));

  Future<List<VideoThumbnailCue>> loadTrack(
    String? trackAddress, {
    String? baseSource,
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
  }) async {
    final uri = resolveTrackUri(trackAddress, baseSource);
    if (uri == null) return const [];
    final token = cancelToken ?? CancelToken();
    try {
      final bytes = await _loadAsset(
        uri,
        headers,
        token,
        maxBytes: maxTrackBytes,
        extension: '.vtt',
      );
      if (bytes == null || token.isCancelled) return const [];
      final cues = VideoThumbnailVttParser.parse(
        utf8.decode(bytes, allowMalformed: false),
        trackUri: uri,
      );
      final paths = <String, String>{};
      final result = <VideoThumbnailCue>[];
      for (final cue in cues) {
        final key = cue.imageUri.toString();
        final localPath = paths[key] ??= await _loadImage(
              cue.imageUri,
              headers,
              token,
            ) ??
            '';
        if (localPath.isNotEmpty) {
          result.add(cue.copyWith(localPath: localPath));
        }
        if (token.isCancelled) break;
      }
      return token.isCancelled ? const [] : result;
    } catch (_) {
      return const [];
    }
  }

  Future<String?> _loadImage(
    Uri uri,
    Map<String, String> headers,
    CancelToken token,
  ) async {
    if (uri.scheme == 'file') {
      try {
        final file = File.fromUri(uri);
        if (await file.exists() && await file.length() <= maxImageBytes) {
          return file.path;
        }
      } catch (_) {}
      return null;
    }
    if (!_isHttp(uri)) return null;
    final ext = _safeImageExtension(uri.path);
    final bytes = await _loadAsset(
      uri,
      headers,
      token,
      maxBytes: maxImageBytes,
      extension: ext,
    );
    if (bytes == null) return null;
    return (await _cacheFile(uri, headers, ext)).path;
  }

  Future<List<int>?> _loadAsset(
    Uri uri,
    Map<String, String> headers,
    CancelToken token, {
    required int maxBytes,
    required String extension,
  }) async {
    if (uri.scheme == 'file') {
      try {
        final file = File.fromUri(uri);
        if (!await file.exists() || await file.length() > maxBytes) return null;
        return await file.readAsBytes();
      } catch (_) {
        return null;
      }
    }
    final file = await _cacheFile(uri, headers, extension);
    final cached = await _readFresh(file, maxBytes);
    if (cached != null) return cached;
    final response = await _dio.get<ResponseBody>(
      uri.toString(),
      cancelToken: token,
      options: Options(
        headers: Map<String, String>.from(headers),
        responseType: ResponseType.stream,
        receiveTimeout: const Duration(seconds: 8),
        validateStatus: (status) => status == 200,
      ),
    );
    final body = response.data;
    if (body == null || response.statusCode != 200) return null;
    final bytes = await _readLimited(body.stream, maxBytes);
    if (bytes == null || token.isCancelled) return null;
    await file.writeAsBytes(bytes, flush: true);
    await _evictCache(file.parent);
    return bytes;
  }

  Future<List<int>?> _readLimited(Stream<Uint8List> stream, int limit) async {
    final iterator = StreamIterator<Uint8List>(stream);
    final bytes = BytesBuilder(copy: false);
    var total = 0;
    try {
      while (await iterator.moveNext()) {
        final chunk = iterator.current;
        total += chunk.length;
        if (total > limit) {
          await iterator.cancel();
          return null;
        }
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    } finally {
      await iterator.cancel();
    }
  }

  Future<File> _cacheFile(
      Uri uri, Map<String, String> headers, String ext) async {
    final directory = await _directoryProvider();
    await directory.create(recursive: true);
    final key = _cacheKey(uri, headers);
    return File(p.join(directory.path, '$key$ext'));
  }

  static String _cacheKey(Uri uri, Map<String, String> headers) {
    final normalized = headers.entries
        .map((entry) =>
            '${entry.key.trim().toLowerCase()}:${entry.value.trim()}')
        .toList()
      ..sort();
    return sha256
        .convert(utf8.encode('${uri.toString()}|${normalized.join('|')}'))
        .toString();
  }

  Future<List<int>?> _readFresh(File file, int maxBytes) async {
    if (!await file.exists()) return null;
    final age = _now().difference(await file.lastModified());
    if (age.isNegative || age > cacheTtl) {
      await file.delete();
      return null;
    }
    if (await file.length() > maxBytes) {
      await file.delete();
      return null;
    }
    return file.readAsBytes();
  }

  Future<void> _evictCache(Directory directory) async {
    final entries = <(File, DateTime, int)>[];
    var total = 0;
    for (final entity in await directory.list().toList()) {
      if (entity is! File) continue;
      final modified = await entity.lastModified();
      final age = _now().difference(modified);
      if (age.isNegative || age > cacheTtl) {
        await entity.delete();
        continue;
      }
      final length = await entity.length();
      total += length;
      entries.add((entity, modified, length));
    }
    if (total <= maxCacheBytes) return;
    entries.sort((a, b) => a.$2.compareTo(b.$2));
    for (final entry in entries) {
      if (total <= maxCacheBytes) break;
      await entry.$1.delete();
      total -= entry.$3;
    }
  }

  Future<String?> storeGeneratedFrame(
    String sourceIdentity,
    Duration position,
    List<int> bytes,
  ) async {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(sourceIdentity) ||
        bytes.isEmpty ||
        bytes.length > maxImageBytes) return null;
    final directory = await _directoryProvider();
    await directory.create(recursive: true);
    final file = File(p.join(
      directory.path,
      '$sourceIdentity-frame-${position.inMilliseconds}.jpg',
    ));
    await file.writeAsBytes(bytes, flush: true);
    await _evictCache(directory);
    return await file.exists() ? file.path : null;
  }

  Future<List<VideoThumbnailCue>> loadGeneratedFrames(
    String sourceIdentity,
    Duration duration,
  ) async {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(sourceIdentity) ||
        duration <= Duration.zero) return const [];
    final directory = await _directoryProvider();
    if (!await directory.exists()) return const [];
    final framePattern = RegExp('^$sourceIdentity' r'-frame-(\d+)\.jpg$');
    final frames = <(Duration, File)>[];
    for (final entity in await directory.list().toList()) {
      if (entity is! File) continue;
      final match = framePattern.firstMatch(p.basename(entity.path));
      if (match == null) continue;
      final millis = int.tryParse(match[1]!);
      if (millis == null || millis < 0 || millis >= duration.inMilliseconds) {
        continue;
      }
      final age = _now().difference(await entity.lastModified());
      if (age.isNegative ||
          age > cacheTtl ||
          await entity.length() > maxImageBytes) {
        await entity.delete();
        continue;
      }
      frames.add((Duration(milliseconds: millis), entity));
    }
    frames.sort((a, b) => a.$1.compareTo(b.$1));
    final bucketMs = resolveThumbnailBucketDuration(duration).inMilliseconds;
    return [
      for (final frame in frames)
        VideoThumbnailCue(
          start: frame.$1,
          end: Duration(
            milliseconds: (frame.$1.inMilliseconds + bucketMs)
                .clamp(0, duration.inMilliseconds)
                .toInt(),
          ),
          imageUri: frame.$2.uri,
          localPath: frame.$2.path,
        ),
    ];
  }

  static String sourceIdentity(String source, Map<String, String> headers) {
    final localPath = VideoThumbnailSourcePolicy.resolveExistingLocalPath(source);
    if (localPath != null) {
      try {
        final stat = File(localPath).statSync();
        final fingerprint =
            '${Uri.file(localPath).toString()}|${stat.size}|${stat.modified.millisecondsSinceEpoch}';
        return sha256.convert(utf8.encode(fingerprint)).toString();
      } catch (_) {}
    }
    final uri = Uri.tryParse(source.trim());
    if (uri == null) return '';
    return _cacheKey(uri, headers);
  }

  static Uri? resolveTrackUri(String? trackAddress, [String? baseSource]) {
    final trimmed = trackAddress?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final localBase = baseSource != null
        ? VideoThumbnailSourcePolicy.resolveExistingLocalPath(baseSource)
        : null;
    final baseUri = localBase != null
        ? Uri.file(localBase)
        : Uri.tryParse(baseSource?.trim() ?? '');
    final baseIsHttp = baseUri != null && _isHttp(baseUri);

    if (!baseIsHttp) {
      final localTrack =
          VideoThumbnailSourcePolicy.resolveExistingLocalPath(trimmed);
      if (localTrack != null) return Uri.file(localTrack);
      if (localBase != null && !trimmed.contains('://')) {
        final candidate = p.normalize(p.join(p.dirname(localBase), trimmed));
        if (File(candidate).existsSync()) return Uri.file(candidate);
      }
    }

    final track = Uri.tryParse(trimmed);
    if (track == null) return null;
    if (track.hasScheme) return _isHttp(track) ? track : null;
    if (baseUri == null || !_isHttp(baseUri)) return null;
    final resolved = baseUri.resolveUri(track);
    return _isHttp(resolved) ? resolved : null;
  }

  static bool _isHttp(Uri uri) =>
      (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty;

  static String _safeImageExtension(String path) {
    final ext = p.extension(path).toLowerCase();
    return const {'.jpg', '.jpeg', '.png', '.webp'}.contains(ext)
        ? ext
        : '.img';
  }
}
