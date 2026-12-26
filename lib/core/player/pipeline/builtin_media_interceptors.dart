import '../../dsl/dsl_episode_play_resolver.dart';
import '../dash_mpd_resolver.dart';
import '../player_recovery_coordinator.dart';
import '../png_hls_unwrapper.dart';
import 'media_source_pipeline.dart';

/// 剥离 `#isVideo` 后缀并将 PNG 伪装 HLS 转换为边解边播回环代理或本地 TS。
class DisguisedHlsInterceptor extends MediaSourceInterceptor {
  const DisguisedHlsInterceptor();

  @override
  String get name => 'disguised_hls';

  @override
  Future<MediaSourceContext> transform(MediaSourceContext ctx) async {
    final res = await PngHlsUnwrapper.resolveMediaIfDisguised(ctx.url, ctx.headers);
    return ctx.copyWith(url: res.url, headers: res.headers);
  }
}

/// 展开 DASH MPD 分离音视频流。
class DashMpdInterceptor extends MediaSourceInterceptor {
  const DashMpdInterceptor();

  @override
  String get name => 'dash_mpd';

  @override
  Future<MediaSourceContext> transform(MediaSourceContext ctx) async {
    final mpd = await DashMpdResolver.unwrapForPlayback(
      ctx.url,
      existingAudioUrl: ctx.audioUrl,
      headers: ctx.headers,
    );
    return ctx.copyWith(
      url: mpd.videoUrl,
      sourceUrl: mpd.videoUrl,
      audioUrl: mpd.audioUrl,
      blocked: mpd.blocked,
    );
  }
}

/// 统一代理、网盘令牌阻断与外部音轨准备。
class MediaTargetPrepareInterceptor extends MediaSourceInterceptor {
  const MediaTargetPrepareInterceptor();

  @override
  String get name => 'media_target_prepare';

  @override
  Future<MediaSourceContext> transform(MediaSourceContext ctx) async {
    final prepared = await PlayerRecoveryCoordinator.prepareMediaTarget(
      ctx.url,
      headers: ctx.headers,
      ruleTitle: ctx.ruleTitle,
      forceProxy: ctx.forceProxy,
    );
    if (DslEpisodePlayResolver.isOpaqueNetdiskToken(prepared.url)) {
      return ctx.copyWith(url: prepared.url, blocked: true);
    }
    final preparedAudio = await PlayerRecoveryCoordinator.prepareExternalAudioTarget(
      ctx.audioUrl,
      headers: ctx.headers,
      ruleTitle: ctx.ruleTitle,
    );
    return ctx.copyWith(
      url: prepared.url,
      headers: prepared.headers,
      audioUrl: preparedAudio,
      proxied: prepared.proxied,
    );
  }
}

/// 默认播放器媒体源预处理管道。
const MediaSourcePipeline defaultMediaSourcePipeline = MediaSourcePipeline([
  DisguisedHlsInterceptor(),
  DashMpdInterceptor(),
  MediaTargetPrepareInterceptor(),
]);
