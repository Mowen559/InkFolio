import 'dart:typed_data';

// ignore: depend_on_referenced_packages
import 'package:image/image.dart' as img;

/// Compact RGB payload passed to [encodeSampledRgbJpeg] inside an isolate.
class SampledRgbThumbnail {
  final Uint8List rgbBytes;
  final int width;
  final int height;
  final int quality;

  const SampledRgbThumbnail({
    required this.rgbBytes,
    required this.width,
    required this.height,
    this.quality = 80,
  });
}

/// Input payload passed to [encodeBgraThumbnailJpeg].
class ThumbnailBgraFrame {
  final Uint8List bytes;
  final int width;
  final int height;
  final int maxWidth;
  final int quality;

  const ThumbnailBgraFrame({
    required this.bytes,
    required this.width,
    required this.height,
    this.maxWidth = 320,
    this.quality = 80,
  });
}

/// Downsamples a raw libmpv BGRA frame into a compact RGB buffer (~170 KB at
/// 320x180) so multi-megabyte 4K frames never cross isolate boundaries twice.
SampledRgbThumbnail? extractSampledRgbPixels(
  Uint8List bgraBytes,
  int width,
  int height, {
  int maxWidth = 320,
  int quality = 80,
}) {
  if (width <= 0 ||
      height <= 0 ||
      bgraBytes.length < width * height * 4 ||
      bgraBytes.length % height != 0) {
    return null;
  }
  final stride = bgraBytes.length ~/ height;
  final targetW = width > maxWidth ? maxWidth : width;
  final targetH = ((height * targetW) / width).round().clamp(1, height);
  final rgb = Uint8List(targetW * targetH * 3);
  var dst = 0;
  for (var y = 0; y < targetH; y++) {
    final sy = (y * height) ~/ targetH;
    final row = sy * stride;
    for (var x = 0; x < targetW; x++) {
      final sx = (x * width) ~/ targetW;
      final offset = row + sx * 4;
      rgb[dst++] = bgraBytes[offset + 2];
      rgb[dst++] = bgraBytes[offset + 1];
      rgb[dst++] = bgraBytes[offset];
    }
  }
  return SampledRgbThumbnail(
    rgbBytes: rgb,
    width: targetW,
    height: targetH,
    quality: quality,
  );
}

/// Fast 32-bit FNV-1a signature over [SampledRgbThumbnail] bytes to reject
/// stale buffered frames retained across rapid seeks.
int computeSampledRgbSignature(SampledRgbThumbnail frame) {
  var hash = 0x811c9dc5;
  final bytes = frame.rgbBytes;
  for (var i = 0; i < bytes.length; i += 8) {
    hash ^= bytes[i];
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  hash ^= frame.width;
  hash = (hash * 0x01000193) & 0xFFFFFFFF;
  hash ^= frame.height;
  return (hash * 0x01000193) & 0xFFFFFFFF;
}

/// Returns `true` when [frame] has nearly uniform pixel values (such as a solid
/// black transition or title card) so repeated identical frames at distinct
/// timestamps cannot be mistaken for a stale scene buffer leak.
bool isUniformSampledRgbFrame(
  SampledRgbThumbnail frame, {
  int maxChannelSpan = 16,
}) {
  final bytes = frame.rgbBytes;
  if (bytes.length < 3) return true;
  var minR = 255;
  var maxR = 0;
  var minG = 255;
  var maxG = 0;
  var minB = 255;
  var maxB = 0;
  for (var i = 0; i + 2 < bytes.length; i += 24) {
    final r = bytes[i];
    final g = bytes[i + 1];
    final b = bytes[i + 2];
    if (r < minR) minR = r;
    if (r > maxR) maxR = r;
    if (g < minG) minG = g;
    if (g > maxG) maxG = g;
    if (b < minB) minB = b;
    if (b > maxB) maxB = b;
    if (maxR - minR > maxChannelSpan ||
        maxG - minG > maxChannelSpan ||
        maxB - minB > maxChannelSpan) {
      return false;
    }
  }
  return true;
}

/// Rejects stale buffered frames across cross-target seeks. Non-uniform scene
/// frames with an identical signature MUST never leak into another bucket even
/// if playback position ticks forward; only uniform transition frames may be
/// confirmed after [elapsed] >= 700ms with clock movement.
bool shouldRejectDuplicateThumbnailFrame({
  required SampledRgbThumbnail frame,
  required int signature,
  required int? lastSignature,
  required bool seekChangedTarget,
  required bool clockAdvanced,
  required Duration elapsed,
}) {
  if (!seekChangedTarget ||
      lastSignature == null ||
      signature != lastSignature) {
    return false;
  }
  if (!isUniformSampledRgbFrame(frame)) {
    return true;
  }
  return !(clockAdvanced && elapsed >= const Duration(milliseconds: 700));
}

/// Encodes a pre-sampled compact RGB thumbnail buffer into JPEG bytes.
Uint8List? encodeSampledRgbJpeg(SampledRgbThumbnail frame) {
  final expected = frame.width * frame.height * 3;
  if (frame.width <= 0 || frame.height <= 0 || frame.rgbBytes.length < expected) {
    return null;
  }
  final out = img.Image.fromBytes(
    width: frame.width,
    height: frame.height,
    bytes: frame.rgbBytes.buffer,
    bytesOffset: frame.rgbBytes.offsetInBytes,
    numChannels: 3,
    order: img.ChannelOrder.rgb,
  );
  return Uint8List.fromList(img.encodeJpg(out, quality: frame.quality));
}

/// Downsamples a raw libmpv BGRA frame and encodes a compact JPEG thumbnail.
Uint8List? encodeBgraThumbnailJpeg(ThumbnailBgraFrame frame) {
  final sampled = extractSampledRgbPixels(
    frame.bytes,
    frame.width,
    frame.height,
    maxWidth: frame.maxWidth,
    quality: frame.quality,
  );
  if (sampled == null) return null;
  return encodeSampledRgbJpeg(sampled);
}

/// Tiered timeout and tolerance budget for background thumbnail decoding.
class ThumbnailDecoderTimeouts {
  final Duration openTimeout;
  final Duration videoParamsTimeout;
  final Duration firstFrameTimeout;
  final Duration seekCommandTimeout;
  final Duration seekReadyTimeout;
  final Duration seekTolerance;
  final Duration frameDecodeBudget;
  final Duration frameCaptureBudget;
  final Duration screenshotTimeout;
  final int maxScreenshotAttempts;

  const ThumbnailDecoderTimeouts({
    required this.openTimeout,
    required this.videoParamsTimeout,
    required this.firstFrameTimeout,
    required this.seekCommandTimeout,
    required this.seekReadyTimeout,
    required this.seekTolerance,
    required this.frameDecodeBudget,
    required this.frameCaptureBudget,
    required this.screenshotTimeout,
    required this.maxScreenshotAttempts,
  });

  const ThumbnailDecoderTimeouts.local()
      : openTimeout = const Duration(seconds: 4),
        videoParamsTimeout = const Duration(seconds: 6),
        firstFrameTimeout = const Duration(seconds: 3),
        seekCommandTimeout = const Duration(seconds: 4),
        seekReadyTimeout = const Duration(seconds: 4),
        seekTolerance = const Duration(seconds: 2),
        frameDecodeBudget = const Duration(milliseconds: 1600),
        frameCaptureBudget = const Duration(seconds: 14),
        screenshotTimeout = const Duration(milliseconds: 2500),
        maxScreenshotAttempts = 2;

  const ThumbnailDecoderTimeouts.network()
      : openTimeout = const Duration(seconds: 10),
        videoParamsTimeout = const Duration(seconds: 12),
        firstFrameTimeout = const Duration(seconds: 6),
        seekCommandTimeout = const Duration(seconds: 8),
        seekReadyTimeout = const Duration(seconds: 10),
        seekTolerance = const Duration(seconds: 10),
        frameDecodeBudget = const Duration(seconds: 5),
        frameCaptureBudget = const Duration(seconds: 24),
        screenshotTimeout = const Duration(milliseconds: 4000),
        maxScreenshotAttempts = 3;
}

/// Network parity, proxy coexistence, and lightweight mpv tuning for previews.
class VideoThumbnailDecoderPolicy {
  static const List<Duration> steppedPollIntervals = [
    Duration(milliseconds: 80),
    Duration(milliseconds: 100),
    Duration(milliseconds: 140),
    Duration(milliseconds: 200),
  ];

  static Duration pollDelayForAttempt(int attempt) {
    if (attempt <= 0) return steppedPollIntervals.first;
    if (attempt >= steppedPollIntervals.length) {
      return steppedPollIntervals.last;
    }
    return steppedPollIntervals[attempt];
  }

  static bool isNetworkSource(String source) {
    final uri = Uri.tryParse(source.trim());
    if (uri == null || !uri.hasScheme) return false;
    final scheme = uri.scheme.toLowerCase();
    return (scheme == 'http' || scheme == 'https') && uri.host.isNotEmpty;
  }

  static bool isLoopbackProxySource(String source) {
    final uri = Uri.tryParse(source.trim());
    if (uri == null || !uri.hasScheme) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    return host == '127.0.0.1' || host == 'localhost' || host == '::1';
  }

  /// Removes `fast_threads` on loopback `/proxy` URLs so thumbnail decoding
  /// uses a single connection and never competes with primary fast-range playback.
  static String preparePlaybackSource(String source) {
    final trimmed = source.trim();
    if (!isLoopbackProxySource(trimmed)) return trimmed;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.path != '/proxy') return trimmed;
    if (!uri.queryParameters.containsKey('fast_threads')) return trimmed;
    final next = Map<String, String>.from(uri.queryParameters)
      ..remove('fast_threads');
    if (next.isEmpty) {
      return Uri(
        scheme: uri.scheme,
        userInfo: uri.userInfo.isNotEmpty ? uri.userInfo : null,
        host: uri.host,
        port: uri.hasPort ? uri.port : null,
        path: uri.path,
        fragment: uri.hasFragment ? uri.fragment : null,
      ).toString();
    }
    return uri.replace(queryParameters: next).toString();
  }

  static ThumbnailDecoderTimeouts timeoutsFor(String source) =>
      isNetworkSource(source)
          ? const ThumbnailDecoderTimeouts.network()
          : const ThumbnailDecoderTimeouts.local();

  static String? resolveUserAgent(Map<String, String> headers) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == 'user-agent') {
        final value = entry.value.trim();
        if (value.isNotEmpty) return value;
      }
    }
    return null;
  }

  static Map<String, String> buildMpvOverrides({
    required bool isNetworkSource,
  }) =>
      <String, String>{
        'vo': 'null',
        'ao': 'null',
        'vid': 'auto',
        'hwdec': 'no',
        'aid': 'no',
        'sid': 'no',
        'sub-auto': 'no',
        'cache-pause': 'no',
        'vd-lavc-skiploopfilter': 'all',
        if (isNetworkSource) ...{
          'hr-seek': 'no',
          'cache-secs': '12',
          'demuxer-readahead-secs': '6',
          'demuxer-max-bytes': '16MiB',
          'demuxer-max-back-bytes': '4MiB',
          'demuxer-lavf-probesize': '1048576',
          'demuxer-lavf-analyzeduration': '1.0',
        },
      };
}
