import '../player/audio_service.dart';
export '../player/audio_service.dart';

/// 全局常驻音频中枢兼容代理 (统一单一事实源)
class GlobalAudioService {
  static AudioService get instance => AudioService.instance;
}
