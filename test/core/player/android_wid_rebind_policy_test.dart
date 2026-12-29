import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/src/video_controller/android_video_controller/android_wid_rebind_policy.dart';

void main() {
  group('resolveWidRebindAction', () {
    test('wid == 0 detaches output without seeking', () {
      final d = resolveWidRebindAction(
        wid: 0,
        configuredVo: 'gpu',
        hasBoundSurfaceOnce: true,
        wasPlaying: true,
        anchorPosition: const Duration(minutes: 12, seconds: 30),
      );
      expect(d.isDetach, isTrue);
      expect(d.voValue, 'null');
      expect(d.vidValue, 'no');
      expect(d.seekAction, WidSeekAction.none);
      expect(d.seekTarget, isNull);
      expect(d.resumeIfPaused, isFalse);
    });

    test('first surface bind skips seeking even with non-zero position', () {
      final d = resolveWidRebindAction(
        wid: 42,
        configuredVo: 'gpu',
        hasBoundSurfaceOnce: false,
        wasPlaying: true,
        anchorPosition: const Duration(minutes: 3),
      );
      expect(d.isDetach, isFalse);
      expect(d.voValue, 'gpu');
      expect(d.seekAction, WidSeekAction.none);
      expect(d.resumeIfPaused, isFalse);
    });

    test('playing gpu rebind resumes seamlessly with zero seek', () {
      final d = resolveWidRebindAction(
        wid: 99,
        configuredVo: 'gpu',
        hasBoundSurfaceOnce: true,
        wasPlaying: true,
        anchorPosition: const Duration(minutes: 8, seconds: 15),
      );
      expect(d.isDetach, isFalse);
      expect(d.voValue, 'gpu');
      expect(d.vidValue, 'auto');
      expect(d.seekAction, WidSeekAction.none);
      expect(d.seekTarget, isNull);
      expect(d.resumeIfPaused, isTrue);
    });

    test('paused gpu rebind refreshes at snapshot anchor instead of zero', () {
      const anchor = Duration(minutes: 5, seconds: 42);
      final d = resolveWidRebindAction(
        wid: 108,
        configuredVo: 'gpu',
        hasBoundSurfaceOnce: true,
        wasPlaying: false,
        anchorPosition: anchor,
      );
      expect(d.isDetach, isFalse);
      expect(d.seekAction, WidSeekAction.seekToAnchor);
      expect(d.seekTarget, anchor);
      expect(d.resumeIfPaused, isFalse);
    });

    test('mediacodec_embed rebind refreshes at snapshot anchor while playing', () {
      const anchor = Duration(minutes: 14, seconds: 5);
      final d = resolveWidRebindAction(
        wid: 120,
        configuredVo: 'mediacodec_embed',
        hasBoundSurfaceOnce: true,
        wasPlaying: true,
        anchorPosition: anchor,
      );
      expect(d.isDetach, isFalse);
      expect(d.voValue, 'mediacodec_embed');
      expect(d.vidValue, 'auto');
      expect(d.seekAction, WidSeekAction.seekToAnchor);
      expect(d.seekTarget, anchor);
      expect(d.resumeIfPaused, isTrue);
    });

    test('rebind at Duration.zero never triggers redundant seek', () {
      final d = resolveWidRebindAction(
        wid: 77,
        configuredVo: 'mediacodec_embed',
        hasBoundSurfaceOnce: true,
        wasPlaying: false,
        anchorPosition: Duration.zero,
      );
      expect(d.seekAction, WidSeekAction.none);
      expect(d.seekTarget, isNull);
    });
  });
}
