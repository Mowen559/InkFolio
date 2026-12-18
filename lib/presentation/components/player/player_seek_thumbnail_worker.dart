import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/player/video_thumbnail_catalog.dart';
import '../../../core/player/video_thumbnail_frame_generator.dart';
import '../../../core/player/video_thumbnail_track_service.dart';
import '../../../core/player/video_thumbnail_work_lifecycle.dart';
import '../../../core/player/video_thumbnail_request_scheduler.dart';
import 'player_seek_thumbnail_decoder.dart';

export '../../../core/player/video_thumbnail_catalog.dart';
export 'player_seek_thumbnail_preview.dart';

class PlayerSeekThumbnailWorker extends StatefulWidget {
  final VideoThumbnailCatalog catalog;
  final String source;
  final String? trackUrl;
  final Map<String, String> headers;
  final Duration duration;
  final Duration? previewPosition;
  final bool isPreviewActive;
  final bool hasRenderedFirstFrame;
  final bool isBuffering;
  final bool isLive;
  final PlayerSeekThumbnailDecoder? decoder;
  final VideoThumbnailTrackService? trackService;

  const PlayerSeekThumbnailWorker({
    super.key,
    required this.catalog,
    required this.source,
    required this.headers,
    required this.duration,
    required this.previewPosition,
    required this.isPreviewActive,
    required this.hasRenderedFirstFrame,
    required this.isBuffering,
    required this.isLive,
    this.trackUrl,
    this.decoder,
    this.trackService,
  });

  @override
  State<PlayerSeekThumbnailWorker> createState() =>
      _PlayerSeekThumbnailWorkerState();
}

class _PlayerSeekThumbnailWorkerState extends State<PlayerSeekThumbnailWorker> {
  static const int _maxConsecutiveFailures = 3;
  final VideoThumbnailWorkLifecycle _lifecycle = VideoThumbnailWorkLifecycle();
  late final VideoThumbnailTrackService _trackService =
      widget.trackService ?? VideoThumbnailTrackService();
  late final PlayerSeekThumbnailDecoder _decoder =
      widget.decoder ?? PlayerSeekThumbnailDecoder();
  late final bool _ownsDecoder = widget.decoder == null;
  late final VideoThumbnailRequestScheduler _scheduler =
      VideoThumbnailRequestScheduler(capture: _captureRequested);
  final Map<int, DateTime> _failedBuckets = {};
  CancelToken? _captureToken;
  Timer? _idleReleaseTimer;
  Duration? _activeBucket;
  String? _preparedIdentity;
  String? _sessionIdentity;
  int _sessionGeneration = 0;
  int _consecutiveFailures = 0;

  String get _identity {
    final base = VideoThumbnailTrackService.sourceIdentity(
      widget.source,
      widget.headers,
    );
    final track = widget.trackUrl?.trim() ?? '';
    final finite = widget.duration > Duration.zero ? '1' : '0';
    return '$base|$track|$finite';
  }

  bool get _canRun =>
      widget.hasRenderedFirstFrame &&
      !widget.isBuffering &&
      widget.duration > Duration.zero;

  @override
  void initState() {
    super.initState();
    _syncWork();
  }

  @override
  void didUpdateWidget(covariant PlayerSeekThumbnailWorker oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncWork(oldWidget);
  }

  void _syncWork([PlayerSeekThumbnailWorker? oldWidget]) {
    final identity = _identity;
    final identityChanged = _sessionIdentity != identity;
    if (identityChanged) {
      final hadPreviousSession = _sessionIdentity != null;
      _sessionIdentity = identity;
      _sessionGeneration++;
      _preparedIdentity = null;
      _consecutiveFailures = 0;
      _failedBuckets.clear();
      _cancelCaptureWork();
      if (hadPreviousSession) _decoder.release();
    }
    widget.catalog.select(identity, duration: widget.duration);
    _lifecycle.update(
      identity: identity,
      firstFrameReady: widget.hasRenderedFirstFrame,
      buffering: widget.isBuffering,
      run: (token, generation) => _prepare(identity, token, generation),
    );
    if (!_canRun) {
      _cancelCaptureWork();
      if (!widget.hasRenderedFirstFrame || widget.duration <= Duration.zero) {
        _preparedIdentity = null;
        _decoder.release();
      }
      return;
    }

    final targetChanged = oldWidget == null ||
        identityChanged ||
        oldWidget.previewPosition != widget.previewPosition ||
        oldWidget.isPreviewActive != widget.isPreviewActive ||
        oldWidget.isBuffering != widget.isBuffering ||
        oldWidget.hasRenderedFirstFrame != widget.hasRenderedFirstFrame;
    if (targetChanged) _syncPreviewTarget();
  }

  void _syncPreviewTarget() {
    final target = widget.previewPosition;
    if (!_canRun) {
      if (widget.isPreviewActive && target != null) {
        _trace(
          'preview work blocked firstFrame=${widget.hasRenderedFirstFrame} '
          'buffering=${widget.isBuffering} duration=${widget.duration.inSeconds}s',
        );
      }
      return;
    }
    if (_preparedIdentity != _identity) {
      if (widget.isPreviewActive && target != null) {
        _trace('preview waiting for track/cache preparation');
      }
      return;
    }
    if (widget.isPreviewActive && target != null && !kIsWeb) {
      final bucket = VideoThumbnailFrameGenerator.bucketStart(
        target,
        widget.duration,
      );
      if (_captureToken != null &&
          !_captureToken!.isCancelled &&
          bucket != null &&
          _activeBucket == bucket) {
        return;
      }
    }
    _captureToken?.cancel('seek target changed');
    _captureToken = null;
    _activeBucket = null;
    if (widget.isPreviewActive && target != null && !kIsWeb) {
      _idleReleaseTimer?.cancel();
      _idleReleaseTimer = null;
      if (widget.catalog.cueAt(target) == null) {
        _trace('preview target queued=${target.inSeconds}s');
        _scheduler.request(target);
      } else {
        _trace('preview cue available=${target.inSeconds}s');
        _scheduler.cancel();
      }
    } else {
      _scheduler.cancel();
      if (!widget.isPreviewActive) {
        _idleReleaseTimer?.cancel();
        _idleReleaseTimer = Timer(const Duration(seconds: 10), () {
          if (mounted && !widget.isPreviewActive) _decoder.release();
        });
      }
    }
  }

  Future<void> _prepare(
    String identity,
    CancelToken token,
    int generation,
  ) async {
    final source = widget.source;
    final trackUrl = widget.trackUrl?.trim() ?? '';
    final headers = Map<String, String>.from(widget.headers);
    final duration = widget.duration;
    try {
      if (trackUrl.isNotEmpty) {
        final cues = await _trackService.loadTrack(
          trackUrl,
          baseSource: source,
          headers: headers,
          cancelToken: token,
        );
        if (_lifecycle.isCurrent(generation, token) && cues.isNotEmpty) {
          widget.catalog.replace(identity, cues);
          _trace('loaded declared track cues=${cues.length}');
          return;
        }
      }
      if (kIsWeb || !_lifecycle.isCurrent(generation, token)) return;
      final frameIdentity =
          VideoThumbnailTrackService.sourceIdentity(source, headers);
      final cached =
          await _trackService.loadGeneratedFrames(frameIdentity, duration);
      if (!_lifecycle.isCurrent(generation, token)) return;
      if (cached.isNotEmpty) widget.catalog.replace(identity, cached);
      _trace('loaded cached frames=${cached.length}');
    } catch (_) {
      // Thumbnail preparation is optional; the time label stays available.
    } finally {
      if (_lifecycle.isCurrent(generation, token)) {
        _preparedIdentity = identity;
        _syncPreviewTarget();
      }
    }
  }

  bool _shouldSkipCapture(
    Duration? bucket,
    String identity,
    String source,
  ) {
    if (bucket == null) {
      _trace('skip invalid target or duration');
      return true;
    }
    if (VideoThumbnailSourcePolicy.eligibleSource(
          source,
          duration: widget.duration,
          isLive: widget.isLive,
        ) ==
        null) {
      _trace('skip ineligible source');
      return true;
    }
    if (_preparedIdentity != identity) {
      _trace('skip decoder preparation pending');
      return true;
    }
    final failedUntil = _failedBuckets[bucket.inMilliseconds];
    if (failedUntil != null && DateTime.now().isBefore(failedUntil)) {
      _trace('skip recent failure bucket=${bucket.inSeconds}s');
      return true;
    }
    return false;
  }

  Future<void> _captureRequested(Duration target, int requestId) async {
    final identity = _identity;
    final session = _sessionGeneration;
    final source = widget.source;
    final headers = Map<String, String>.from(widget.headers);
    final duration = widget.duration;
    final bucket = VideoThumbnailFrameGenerator.bucketStart(target, duration);
    if (_shouldSkipCapture(bucket, identity, source)) return;
    _trace(
        'capture request target=${target.inSeconds}s bucket=${bucket!.inSeconds}s');
    final token = CancelToken();
    _captureToken = token;
    _activeBucket = bucket;
    try {
      final ready = await _decoder.prepare(
        identity: identity,
        source: source,
        headers: headers,
        initialPosition: target,
        isCurrent: () => _isSessionAlive(identity, session),
      );
      if (!ready) {
        if (_isCaptureCurrent(identity, session, requestId, token)) {
          _rememberFailure(bucket.inMilliseconds);
        }
        return;
      }
      if (!_isCaptureCurrent(identity, session, requestId, token)) return;
      final cue =
          await VideoThumbnailFrameGenerator(cache: _trackService).captureAt(
        source: source,
        headers: headers,
        duration: duration,
        isLive: widget.isLive,
        position: target,
        cancelToken: token,
        capture: (time) => _decoder.capture(
          time,
          isCurrent: () => _isCaptureCurrent(identity, session, requestId, token),
        ),
      );
      if (cue != null &&
          _isCaptureCurrent(identity, session, requestId, token)) {
        widget.catalog.publish(identity, cue);
        _failedBuckets.remove(bucket.inMilliseconds);
        _consecutiveFailures = 0;
        _trace('published frame bucket=${bucket.inSeconds}s');
      } else if (!_isCaptureCurrent(identity, session, requestId, token)) {
        return;
      } else {
        _trace('no frame produced bucket=${bucket.inSeconds}s');
        _rememberFailure(bucket.inMilliseconds);
      }
    } catch (_) {
      if (_isCaptureCurrent(identity, session, requestId, token)) {
        _trace('frame capture failed');
        _rememberFailure(bucket.inMilliseconds);
      }
    } finally {
      if (!token.isCancelled) token.cancel('capture finished');
      if (identical(_captureToken, token)) {
        _captureToken = null;
        _activeBucket = null;
      }
    }
  }

  bool _isCaptureCurrent(
    String identity,
    int session,
    int requestId,
    CancelToken token,
  ) =>
      _isSessionAlive(identity, session) &&
      !widget.isBuffering &&
      widget.isPreviewActive &&
      _scheduler.isCurrent(requestId) &&
      !token.isCancelled;

  bool _isSessionAlive(String identity, int session) =>
      mounted &&
      widget.hasRenderedFirstFrame &&
      widget.duration > Duration.zero &&
      _identity == identity &&
      _preparedIdentity == identity &&
      _sessionGeneration == session;

  void _rememberFailure(int bucket) {
    _failedBuckets[bucket] = DateTime.now().add(const Duration(seconds: 3));
    if (_failedBuckets.length > 128) {
      _failedBuckets.remove(_failedBuckets.keys.first);
    }
    _consecutiveFailures++;
    if (_consecutiveFailures >= _maxConsecutiveFailures) {
      _consecutiveFailures = 0;
      _decoder.release();
    }
  }

  void _trace(String message) {
    if (kDebugMode) debugPrint('[SeekThumbnail] $message');
  }

  void _cancelCaptureWork() {
    _scheduler.cancel();
    _captureToken?.cancel('thumbnail work suspended');
    _captureToken = null;
    _activeBucket = null;
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();

  @override
  void dispose() {
    _idleReleaseTimer?.cancel();
    _idleReleaseTimer = null;
    _sessionGeneration++;
    _scheduler.dispose();
    _captureToken?.cancel('thumbnail worker disposed');
    _captureToken = null;
    _activeBucket = null;
    _lifecycle.dispose();
    if (_ownsDecoder) {
      _decoder.dispose();
    } else {
      _decoder.release();
    }
    super.dispose();
  }
}
