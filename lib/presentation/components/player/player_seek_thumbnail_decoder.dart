import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../../../core/player/player_config.dart';
import '../../../core/player/video_thumbnail_decoder_policy.dart';
import '../../../core/player/video_thumbnail_seek_readiness.dart';

/// Owns the isolated offscreen libmpv instance used for on-demand preview frames.
class PlayerSeekThumbnailDecoder extends ChangeNotifier {
  Player? _player;
  Future<bool>? _opening;
  String? _identity;
  ThumbnailDecoderTimeouts _timeouts = const ThumbnailDecoderTimeouts.local();
  bool _isNetworkSource = false;
  int _videoWidth = 0;
  int _videoHeight = 0;
  int? _lastFrameSignature;
  Duration? _lastSignaturePosition;
  bool _disposed = false;

  Future<bool> prepare({
    required String identity,
    required String source,
    required Map<String, String> headers,
    required bool Function() isCurrent,
    Duration? initialPosition,
  }) async {
    if (_disposed || !isCurrent()) return false;
    if (_identity == identity && _player != null) {
      _trace('reuse decoder');
      final opening = _opening;
      return opening == null || await opening;
    }

    _trace('create decoder');
    release();
    final effectiveSource =
        VideoThumbnailDecoderPolicy.preparePlaybackSource(source);
    final isNetwork = VideoThumbnailDecoderPolicy.isNetworkSource(effectiveSource);
    final timeouts = VideoThumbnailDecoderPolicy.timeoutsFor(effectiveSource);
    final player = Player(
      configuration: buildDeepCloudPlayerConfiguration(
        title: 'DeepCloud thumbnail preview',
        muted: true,
        bufferSize: isNetwork ? 16 * 1024 * 1024 : 4 * 1024 * 1024,
      ),
    );
    _player = player;
    _identity = identity;
    _timeouts = timeouts;
    _isNetworkSource = isNetwork;
    _videoWidth = 0;
    _videoHeight = 0;
    _lastFrameSignature = null;
    _lastSignaturePosition = null;
    notifyListeners();

    final opening = _open(
      player,
      effectiveSource,
      headers,
      timeouts,
      isNetwork,
      isCurrent,
      initialPosition: initialPosition,
    );
    _opening = opening;
    final ready = await opening;
    if (identical(_opening, opening) && ready) _opening = null;
    if (!ready) {
      if (identical(_player, player)) release();
      return false;
    }
    return identical(_player, player);
  }

  Future<void> _configureDecoderPlayer(
    Player player, {
    required String source,
    required Map<String, String> headers,
    required bool isNetwork,
    required bool Function() isCurrent,
  }) async {
    final platform = player.platform as dynamic;
    final overrides =
        VideoThumbnailDecoderPolicy.buildMpvOverrides(isNetworkSource: isNetwork);
    for (final entry in overrides.entries) {
      if (_disposed || !isCurrent()) return;
      try {
        await platform.setProperty(entry.key, entry.value);
      } catch (_) {}
    }
    if (_disposed || !isCurrent()) return;
    final isLoopback = VideoThumbnailDecoderPolicy.isLoopbackProxySource(source);
    await configurePlayerDirectAndUa(
      player,
      userAgent: VideoThumbnailDecoderPolicy.resolveUserAgent(headers),
      targetUrl: source,
      networkTimeoutSeconds: isLoopback ? 30 : 15,
      isLocalFile: !isNetwork,
      isLiveStream: false,
      applyPictureConfig: false,
      isCancelled: () => _disposed || !isCurrent(),
    );
  }

  Future<bool> _open(
    Player player,
    String source,
    Map<String, String> headers,
    ThumbnailDecoderTimeouts timeouts,
    bool isNetwork,
    bool Function() isCurrent, {
    Duration? initialPosition,
  }) async {
    try {
      await _configureDecoderPlayer(
        player,
        source: source,
        headers: headers,
        isNetwork: isNetwork,
        isCurrent: isCurrent,
      );
      if (!isCurrent()) return false;
      final startAt = (initialPosition != null &&
              initialPosition > const Duration(seconds: 2))
          ? initialPosition
          : null;
      await player
          .open(
            Media(
              source,
              httpHeaders: headers.isNotEmpty ? headers : null,
              start: startAt,
            ),
            play: true,
          )
          .timeout(timeouts.openTimeout);
      _trace('media open queued');
      final params = await player.stream.videoParams
          .firstWhere((params) => (params.w ?? 0) > 0 && (params.h ?? 0) > 0)
          .timeout(timeouts.videoParamsTimeout);
      if (identical(_player, player)) {
        _videoWidth = params.w ?? 0;
        _videoHeight = params.h ?? 0;
      }
      _trace('video track ready ${params.w}x${params.h}');
      await Future<void>.delayed(const Duration(milliseconds: 180));
      if (!isCurrent()) {
        await player.pause().catchError((_) {});
        return false;
      }
      await player.pause().timeout(const Duration(seconds: 1));
      _trace('decoder paused and ready');
      return isCurrent();
    } on TimeoutException {
      _trace('media readiness timed out');
      return false;
    } catch (error) {
      _trace('media readiness failed (${error.runtimeType})');
      return false;
    }
  }

  Future<Uint8List?> capture(
    Duration time, {
    required bool Function() isCurrent,
  }) async {
    final player = _player;
    if (player == null || !isCurrent()) return null;
    try {
      _trace('seek start target=${time.inSeconds}s');
      final beforeSeek = player.state.position;
      final seekChangedTarget =
          (beforeSeek - time).inMilliseconds.abs() > 500 ||
              (_lastSignaturePosition != null &&
                  (_lastSignaturePosition! - time).inMilliseconds.abs() > 500);
      final alreadyNear = VideoThumbnailSeekReadiness.isNearTarget(
        beforeSeek,
        time,
        tolerance: _isNetworkSource
            ? const Duration(seconds: 2)
            : const Duration(milliseconds: 500),
      );
      if (!alreadyNear) {
        await player.seek(time).timeout(_timeouts.seekCommandTimeout);
        final positionReady =
            await VideoThumbnailSeekReadiness.waitUntilNearTarget(
          readPosition: () => player.state.position,
          target: time,
          isCurrent: isCurrent,
          timeout: _timeouts.seekReadyTimeout,
          tolerance: _timeouts.seekTolerance,
          previousPosition: beforeSeek,
        );
        if (!positionReady) {
          _trace('seek not ready actual=${player.state.position.inSeconds}s');
          return null;
        }
      }
      _trace('seek ready actual=${player.state.position.inSeconds}s');
      return await _playUntilFrameCaptured(
        player,
        targetTime: time,
        isCurrent: isCurrent,
        seekChangedTarget: seekChangedTarget,
      );
    } on TimeoutException {
      _trace('seek or screenshot timed out');
      return null;
    } catch (error) {
      _trace('capture failed (${error.runtimeType})');
      return null;
    }
  }

  Future<Uint8List?> _playUntilFrameCaptured(
    Player player, {
    required Duration targetTime,
    required bool Function() isCurrent,
    bool seekChangedTarget = true,
  }) async {
    await player.play().timeout(const Duration(seconds: 1));
    final anchorPos = player.state.position;
    SampledRgbThumbnail? sampledReady;
    Uint8List? rawFallback;
    try {
      final stopwatch = Stopwatch()..start();
      var attempt = 0;
      await Future<void>.delayed(
        VideoThumbnailDecoderPolicy.pollDelayForAttempt(0),
      );
      while (isCurrent() && stopwatch.elapsed < _timeouts.frameDecodeBudget) {
        attempt++;
        final raw = await player
            .screenshot(format: null)
            .timeout(_timeouts.screenshotTimeout);
        _trace('raw screenshot attempt=$attempt bytes=${raw?.length ?? 0}');
        if (raw != null && raw.isNotEmpty) {
          final w = _videoWidth > 0 ? _videoWidth : (player.state.width ?? 0);
          final h = _videoHeight > 0 ? _videoHeight : (player.state.height ?? 0);
          final sampled =
              (w > 0 && h > 0) ? extractSampledRgbPixels(raw, w, h) : null;
          if (sampled == null) {
            rawFallback = raw;
            break;
          }
          final sig = computeSampledRgbSignature(sampled);
          final clockAdvanced =
              (player.state.position - anchorPos).inMilliseconds.abs() >= 80;
          final isDuplicateStale = shouldRejectDuplicateThumbnailFrame(
            frame: sampled,
            signature: sig,
            lastSignature: _lastFrameSignature,
            seekChangedTarget: seekChangedTarget,
            clockAdvanced: clockAdvanced,
            elapsed: stopwatch.elapsed,
          );
          if (!isDuplicateStale) {
            _lastFrameSignature = sig;
            _lastSignaturePosition = targetTime;
            sampledReady = sampled;
            break;
          }
          _trace('skipping stale frame sig=$sig');
        }
        if (!isCurrent() || stopwatch.elapsed >= _timeouts.frameDecodeBudget) {
          break;
        }
        await Future<void>.delayed(
          VideoThumbnailDecoderPolicy.pollDelayForAttempt(attempt),
        );
      }
    } finally {
      await player.pause().timeout(const Duration(seconds: 1)).catchError((_) {});
    }
    if (!isCurrent()) return null;
    if (sampledReady != null) {
      final jpg = await compute(encodeSampledRgbJpeg, sampledReady);
      _trace('encoded thumbnail bytes=${jpg?.length ?? 0}');
      if (jpg != null && jpg.isNotEmpty) return jpg;
    }
    if (rawFallback == null) return null;
    final fallback = await player
        .screenshot(format: 'image/jpeg')
        .timeout(_timeouts.screenshotTimeout);
    _trace('fallback jpeg bytes=${fallback?.length ?? 0}');
    return (fallback != null && fallback.isNotEmpty) ? fallback : null;
  }

  void release() {
    if (_disposed) return;
    final player = _player;
    _player = null;
    _opening = null;
    _identity = null;
    _videoWidth = 0;
    _videoHeight = 0;
    _lastFrameSignature = null;
    _lastSignaturePosition = null;
    if (player != null) {
      _trace('release decoder');
      unawaited(player.dispose());
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    final player = _player;
    _player = null;
    _opening = null;
    _identity = null;
    if (player != null) unawaited(player.dispose());
    super.dispose();
  }

  void _trace(String message) {
    if (kDebugMode) debugPrint('[SeekThumbnail] $message');
  }
}
