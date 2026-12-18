import 'dart:async';
import '../player/audio_service.dart';
import '../player/desktop_lyric_controller.dart';
import 'native_agent_bridge.dart';

/// 统合视频播放页与全局 AudioService 的系统 MediaSession 桥梁
class AgentMediaBridge {
  static Future<bool> Function(String command, Map<String, dynamic> args)? activeVideoMediaHandler;

  static void attachToAudioService() {
    final audio = AudioService.instance;
    unawaited(DesktopLyricController.instance.initAndAttach(audio));
    NativeAgentBridge.instance.onMediaCommand = (command, args) async {
      final videoHandler = activeVideoMediaHandler;
      if (videoHandler != null && await videoHandler(command, args)) {
        return;
      }
      switch (command) {
        case 'play':
        case 'pause':
          await audio.togglePlayPause();
        case 'next':
          await audio.next();
        case 'prev':
          await audio.previous();
        case 'seekTo':
          final posMs = (args['positionMs'] as num?)?.toInt() ?? 0;
          await audio.seek(Duration(milliseconds: posMs));
      }
    };
  }

  static void syncAudioNowPlaying() {
    final audio = AudioService.instance;
    final track = audio.currentTrack;
    if (track == null) return;
    NativeAgentBridge.instance.updateMediaSession(
      title: track.title,
      subtitle: track.artist,
      isPlaying: audio.isPlaying,
      positionMs: audio.position.inMilliseconds,
      durationMs: audio.duration.inMilliseconds,
    );
  }
}
