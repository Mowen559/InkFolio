import 'dart:typed_data';

import 'package:deepcloud_mobile/core/player/video_thumbnail_decoder_policy.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:image/image.dart' as img;

void main() {
  test('strips fast_threads only on loopback proxy URLs', () {
    const proxied =
        'http://127.0.0.1:18000/proxy?url=https%3A%2F%2Fcdn.test%2Fv.mp4&fast_threads=8';
    final stripped = VideoThumbnailDecoderPolicy.preparePlaybackSource(proxied);
    final strippedUri = Uri.parse(stripped);
    expect(strippedUri.queryParameters['url'], 'https://cdn.test/v.mp4');
    expect(strippedUri.queryParameters.containsKey('fast_threads'), isFalse);

    const onlyFast = 'http://localhost:18000/proxy?fast_threads=4';
    expect(
      VideoThumbnailDecoderPolicy.preparePlaybackSource(onlyFast),
      'http://localhost:18000/proxy',
    );

    const remote = 'https://cdn.example/movie.mp4?fast_threads=8&token=1';
    expect(VideoThumbnailDecoderPolicy.preparePlaybackSource(remote), remote);
  });

  test('distinguishes network vs local sources and builds tiered timeouts', () {
    expect(
      VideoThumbnailDecoderPolicy.isNetworkSource('https://cdn.test/a.m3u8'),
      isTrue,
    );
    expect(
      VideoThumbnailDecoderPolicy.isNetworkSource('http://127.0.0.1:18000/proxy?url=x'),
      isTrue,
    );
    expect(
      VideoThumbnailDecoderPolicy.isNetworkSource(r'C:\videos\demo.mp4'),
      isFalse,
    );
    expect(
      VideoThumbnailDecoderPolicy.isNetworkSource('file:///C:/videos/demo.mp4'),
      isFalse,
    );

    final networkTimeouts =
        VideoThumbnailDecoderPolicy.timeoutsFor('https://cdn.test/a.m3u8');
    final localTimeouts =
        VideoThumbnailDecoderPolicy.timeoutsFor('file:///C:/videos/demo.mp4');
    expect(networkTimeouts.openTimeout, greaterThan(localTimeouts.openTimeout));
    expect(
      networkTimeouts.videoParamsTimeout,
      greaterThan(localTimeouts.videoParamsTimeout),
    );
    expect(networkTimeouts.seekTolerance, const Duration(seconds: 10));
    expect(localTimeouts.seekTolerance, const Duration(seconds: 2));
  });

  test('builds lightweight mpv overrides and resolves User-Agent case-insensitively',
      () {
    final netOverrides =
        VideoThumbnailDecoderPolicy.buildMpvOverrides(isNetworkSource: true);
    expect(netOverrides['vo'], 'null');
    expect(netOverrides['ao'], 'null');
    expect(netOverrides['vid'], 'auto');
    expect(netOverrides['hwdec'], 'no');
    expect(netOverrides['aid'], 'no');
    expect(netOverrides['sid'], 'no');
    expect(netOverrides['sub-auto'], 'no');
    expect(netOverrides['cache-pause'], 'no');
    expect(netOverrides['vd-lavc-skiploopfilter'], 'all');
    expect(netOverrides['hr-seek'], 'no');
    expect(netOverrides['demuxer-max-bytes'], '16MiB');

    final localOverrides =
        VideoThumbnailDecoderPolicy.buildMpvOverrides(isNetworkSource: false);
    expect(localOverrides['vo'], 'null');
    expect(localOverrides['vid'], 'auto');
    expect(localOverrides['hwdec'], 'no');
    expect(localOverrides['aid'], 'no');
    expect(localOverrides.containsKey('hr-seek'), isFalse);

    expect(
      VideoThumbnailDecoderPolicy.resolveUserAgent({
        'referer': 'https://site.test',
        'user-agent': 'Mozilla/5.0 Custom',
      }),
      'Mozilla/5.0 Custom',
    );
    expect(
      VideoThumbnailDecoderPolicy.resolveUserAgent({'Referer': 'https://x'}),
      isNull,
    );
  });

  test('downsamples raw BGRA 4K frame into compact valid JPEG thumbnail', () {
    const w = 640;
    const h = 360;
    final bgra = Uint8List(w * h * 4);
    for (var i = 0; i < bgra.length; i += 4) {
      bgra[i] = 40; // B
      bgra[i + 1] = 120; // G
      bgra[i + 2] = 220; // R
      bgra[i + 3] = 255; // A
    }
    final sampled = extractSampledRgbPixels(bgra, w, h);
    expect(sampled, isNotNull);
    expect(sampled!.width, 320);
    expect(sampled.height, 180);
    expect(sampled.rgbBytes.length, 320 * 180 * 3);

    final jpg = encodeSampledRgbJpeg(sampled);
    expect(jpg, isNotNull);
    expect(jpg!.length, greaterThan(200));
    final decoded = img.decodeJpg(jpg);
    expect(decoded, isNotNull);
    expect(decoded!.width, 320);
    expect(decoded.height, 180);

    expect(
      VideoThumbnailDecoderPolicy.pollDelayForAttempt(0),
      const Duration(milliseconds: 80),
    );
    expect(
      VideoThumbnailDecoderPolicy.pollDelayForAttempt(1),
      const Duration(milliseconds: 100),
    );
    expect(
      VideoThumbnailDecoderPolicy.pollDelayForAttempt(2),
      const Duration(milliseconds: 140),
    );
    expect(
      VideoThumbnailDecoderPolicy.pollDelayForAttempt(5),
      const Duration(milliseconds: 200),
    );

    expect(
      encodeBgraThumbnailJpeg(
        ThumbnailBgraFrame(bytes: Uint8List(10), width: w, height: h),
      ),
      isNull,
    );
  });

  test('computes distinct signatures for different sampled frames', () {
    final frameA = SampledRgbThumbnail(
      rgbBytes: Uint8List.fromList(List<int>.filled(32 * 18 * 3, 12)),
      width: 32,
      height: 18,
    );
    final frameAClone = SampledRgbThumbnail(
      rgbBytes: Uint8List.fromList(List<int>.filled(32 * 18 * 3, 12)),
      width: 32,
      height: 18,
    );
    final mutated = Uint8List.fromList(frameA.rgbBytes);
    mutated[64] = 240;
    final frameB = SampledRgbThumbnail(
      rgbBytes: mutated,
      width: 32,
      height: 18,
    );

    expect(
      computeSampledRgbSignature(frameA),
      computeSampledRgbSignature(frameAClone),
    );
    expect(
      computeSampledRgbSignature(frameA),
      isNot(computeSampledRgbSignature(frameB)),
    );
  });

  test('rejects non-uniform duplicate frames across seeks even after clock ticks',
      () {
    final uniformBlack = SampledRgbThumbnail(
      rgbBytes: Uint8List.fromList(List<int>.filled(32 * 18 * 3, 6)),
      width: 32,
      height: 18,
    );
    final texturedBytes = Uint8List.fromList(List<int>.filled(32 * 18 * 3, 18));
    for (var i = 0; i < 30; i++) {
      texturedBytes[i * 24] = 220;
    }
    final texturedScene = SampledRgbThumbnail(
      rgbBytes: texturedBytes,
      width: 32,
      height: 18,
    );

    expect(isUniformSampledRgbFrame(uniformBlack), isTrue);
    expect(isUniformSampledRgbFrame(texturedScene), isFalse);

    final sceneSig = computeSampledRgbSignature(texturedScene);
    expect(
      shouldRejectDuplicateThumbnailFrame(
        frame: texturedScene,
        signature: sceneSig,
        lastSignature: sceneSig,
        seekChangedTarget: true,
        clockAdvanced: true,
        elapsed: const Duration(milliseconds: 1200),
      ),
      isTrue,
    );

    final blackSig = computeSampledRgbSignature(uniformBlack);
    expect(
      shouldRejectDuplicateThumbnailFrame(
        frame: uniformBlack,
        signature: blackSig,
        lastSignature: blackSig,
        seekChangedTarget: true,
        clockAdvanced: false,
        elapsed: const Duration(milliseconds: 400),
      ),
      isTrue,
    );
    expect(
      shouldRejectDuplicateThumbnailFrame(
        frame: uniformBlack,
        signature: blackSig,
        lastSignature: blackSig,
        seekChangedTarget: true,
        clockAdvanced: true,
        elapsed: const Duration(milliseconds: 720),
      ),
      isFalse,
    );
  });
}
