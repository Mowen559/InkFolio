import 'dart:io';

import 'package:deepcloud_mobile/core/player/player_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  group('Player HLS Proxy & Custom Controls Regression', () {
    test('buildDeepCloudPlayerConfiguration includes httpproxy alongside standard HLS protocols', () {
      final config = buildDeepCloudPlayerConfiguration(
        title: 'T9影院',
        bufferSize: 16 * 1024 * 1024,
      );

      expect(config.title, 'T9影院');
      expect(config.bufferSize, 16 * 1024 * 1024);
      expect(config.protocolWhitelist, equals(kDeepCloudProtocolWhitelist));
      expect(
        config.protocolWhitelist,
        containsAll(<String>[
          'udp',
          'rtp',
          'tcp',
          'tls',
          'data',
          'file',
          'http',
          'https',
          'crypto',
          'httpproxy',
        ]),
      );
      expect(config.logLevel, MPVLogLevel.error);
    });

    test('PlayerPage and AudioService use buildDeepCloudPlayerConfiguration and disable default red controls', () {
      final playerSource = [
        File('lib/presentation/pages/player_page.dart').readAsStringSync(),
        File('lib/presentation/pages/player/player_stage_part.dart').readAsStringSync(),
      ].join('\n');
      final audioSource = File('lib/core/player/audio_service.dart').readAsStringSync();

      expect(
        playerSource.contains('buildDeepCloudPlayerConfiguration('),
        isTrue,
        reason: 'PlayerPage must use buildDeepCloudPlayerConfiguration so HLS streams do not fail with httpproxy whitelist errors behind system proxies.',
      );
      expect(
        playerSource.contains('controls: NoVideoControls'),
        isTrue,
        reason: 'PlayerPage must pass NoVideoControls to media_kit Video so the default red MaterialDesktopVideoControls bar does not appear.',
      );
      expect(
        audioSource.contains('buildDeepCloudPlayerConfiguration('),
        isTrue,
        reason: 'AudioService must use buildDeepCloudPlayerConfiguration for proxy-safe HLS audio playback.',
      );
    });
  });
}
