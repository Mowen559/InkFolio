/// Decision model for Android `wid` (Surface) lifecycle rebinding.
///
/// Prevents unconditional `player.seek(Duration.zero)` when returning from
/// background / desktop floating window / system Picture-in-Picture.
enum WidSeekAction {
  none,
  seekToAnchor,
}

class WidRebindDecision {
  final bool isDetach;
  final String voValue;
  final String vidValue;
  final WidSeekAction seekAction;
  final Duration? seekTarget;
  final bool resumeIfPaused;

  const WidRebindDecision({
    required this.isDetach,
    required this.voValue,
    required this.vidValue,
    required this.seekAction,
    this.seekTarget,
    required this.resumeIfPaused,
  });
}

/// Pure policy resolver for `AndroidVideoController.widListener`.
WidRebindDecision resolveWidRebindAction({
  required int wid,
  required String configuredVo,
  required bool hasBoundSurfaceOnce,
  required bool wasPlaying,
  required Duration anchorPosition,
}) {
  final isMediaCodecEmbed = configuredVo == 'mediacodec_embed';

  // Surface destroyed (e.g. app backgrounded or PiP transition):
  // detach video output only; never seek or drop buffered media.
  if (wid == 0) {
    return const WidRebindDecision(
      isDetach: true,
      voValue: 'null',
      vidValue: 'no',
      seekAction: WidSeekAction.none,
      resumeIfPaused: false,
    );
  }

  // First surface attachment or playback still at start: bind VO without seeking.
  if (!hasBoundSurfaceOnce || anchorPosition <= Duration.zero) {
    return WidRebindDecision(
      isDetach: false,
      voValue: configuredVo,
      vidValue: 'auto',
      seekAction: WidSeekAction.none,
      resumeIfPaused: false,
    );
  }

  // Rebinding after surface destruction while playing on default `vo=gpu`:
  // let libmpv decode the next frame directly onto the new Surface with zero seeks.
  if (!isMediaCodecEmbed && wasPlaying) {
    return WidRebindDecision(
      isDetach: false,
      voValue: configuredVo,
      vidValue: 'auto',
      seekAction: WidSeekAction.none,
      resumeIfPaused: true,
    );
  }

  // Paused state or `mediacodec_embed`: refresh frame at snapshot position,
  // never resetting back to Duration.zero.
  return WidRebindDecision(
    isDetach: false,
    voValue: configuredVo,
    vidValue: 'auto',
    seekAction: WidSeekAction.seekToAnchor,
    seekTarget: anchorPosition,
    resumeIfPaused: wasPlaying,
  );
}
