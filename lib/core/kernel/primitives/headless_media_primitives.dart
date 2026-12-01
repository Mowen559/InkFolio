import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';

class PlaybackSurfaceState {
  final bool isPlaying;
  final bool isBuffering;
  final Duration position;
  final Duration duration;
  final double rate;
  final String? error;
  final bool completed;

  const PlaybackSurfaceState({
    this.isPlaying = false,
    this.isBuffering = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.rate = 1.0,
    this.error,
    this.completed = false,
  });

  Map<String, dynamic> toJson() => {
        'isPlaying': isPlaying,
        'isBuffering': isBuffering,
        'positionMs': position.inMilliseconds,
        'durationMs': duration.inMilliseconds,
        'rate': rate,
        if (error != null) 'error': error,
        'completed': completed,
      };
}

/// 无 UI 视频播放原语接口（供内置播放器与第三方 DSL 播放器共享）
abstract class VideoSurfaceController {
  Stream<PlaybackSurfaceState> get stateStream;
  PlaybackSurfaceState get currentState;
  Future<void> open(String url, {Map<String, String> headers = const {}, Duration? startAt});
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> setRate(double rate);
  Future<void> setVolume(double volume);
  Future<void> dispose();
}

/// 无 UI 音频引擎原语接口
abstract class AudioEngineController {
  Stream<PlaybackSurfaceState> get stateStream;
  PlaybackSurfaceState get currentState;
  Future<void> openTrack(String url, {String title = '', Map<String, String> headers = const {}});
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> setRate(double rate);
  Future<void> dispose();
}

class DocumentStreamMeta {
  final String uri;
  final String fileName;
  final int totalBytes;
  final String mimeType;

  const DocumentStreamMeta({
    required this.uri,
    required this.fileName,
    required this.totalBytes,
    this.mimeType = 'application/octet-stream',
  });

  Map<String, dynamic> toJson() => {
        'uri': uri,
        'fileName': fileName,
        'totalBytes': totalBytes,
        'mimeType': mimeType,
      };
}

/// 无 UI 文档/媒体字节流读取原语（统一本地磁盘与 HTTP Range 远程流）
abstract class DocumentStreamReader {
  Future<DocumentStreamMeta> getMeta();
  Future<List<int>> readChunk(int offset, int length);
  Future<String> readText({Encoding encoding = utf8});
  Future<void> close();
}

class IoDocumentStreamReader implements DocumentStreamReader {
  final String uri;
  final Map<String, String> headers;
  final Dio? dio;
  RandomAccessFile? _raf;
  bool _closed = false;

  IoDocumentStreamReader({required this.uri, this.headers = const {}, this.dio});

  bool get isRemote => uri.startsWith('http://') || uri.startsWith('https://');

  @override
  Future<DocumentStreamMeta> getMeta() async {
    _ensureOpen();
    final fileName = uri.split(RegExp(r'[/\\]')).last;
    if (!isRemote) {
      final f = File(uri);
      final stat = await f.stat();
      return DocumentStreamMeta(uri: uri, fileName: fileName, totalBytes: stat.size);
    }
    final client = dio ?? Dio();
    final resp = await client.head<dynamic>(uri, options: Options(headers: headers, validateStatus: (_) => true));
    final len = int.tryParse(resp.headers.value('content-length') ?? '0') ?? 0;
    final mime = resp.headers.value('content-type') ?? 'application/octet-stream';
    return DocumentStreamMeta(uri: uri, fileName: fileName, totalBytes: len, mimeType: mime);
  }

  @override
  Future<List<int>> readChunk(int offset, int length) async {
    _ensureOpen();
    final safeOffset = offset < 0 ? 0 : offset;
    final safeLength = length.clamp(1, 2 * 1024 * 1024);
    if (!isRemote) {
      _raf ??= await File(uri).open(mode: FileMode.read);
      await _raf!.setPosition(safeOffset);
      return await _raf!.read(safeLength);
    }
    final client = dio ?? Dio();
    final end = safeOffset + safeLength - 1;
    final resp = await client.get<List<int>>(
      uri,
      options: Options(
        responseType: ResponseType.bytes,
        headers: {...headers, 'Range': 'bytes=$safeOffset-$end'},
        validateStatus: (s) => s != null && s >= 200 && s < 400,
      ),
    );
    return resp.data ?? const <int>[];
  }

  @override
  Future<String> readText({Encoding encoding = utf8}) async {
    _ensureOpen();
    if (!isRemote) {
      return encoding.decode(await File(uri).readAsBytes());
    }
    final client = dio ?? Dio();
    final resp = await client.get<List<int>>(
      uri,
      options: Options(responseType: ResponseType.bytes, headers: headers),
    );
    return encoding.decode(resp.data ?? const <int>[]);
  }

  void _ensureOpen() {
    if (_closed) throw StateError('DOCUMENT_STREAM_CLOSED: 流句柄已释放');
  }

  @override
  Future<void> close() async {
    _closed = true;
    final raf = _raf;
    _raf = null;
    if (raf != null) {
      try {
        await raf.close();
      } catch (_) {}
    }
  }
}
