/// 播放器媒体源预处理上下文（在 [MediaSourcePipeline] 中按序变换）。
class MediaSourceContext {
  final String url;
  final String sourceUrl;
  final Map<String, String> headers;
  final String? audioUrl;
  final String? ruleTitle;
  final bool forceProxy;
  final bool proxied;
  final bool blocked;

  const MediaSourceContext({
    required this.url,
    required this.headers,
    String? sourceUrl,
    this.audioUrl,
    this.ruleTitle,
    this.forceProxy = false,
    this.proxied = false,
    this.blocked = false,
  }) : sourceUrl = sourceUrl ?? url;

  MediaSourceContext copyWith({
    String? url,
    String? sourceUrl,
    Map<String, String>? headers,
    String? audioUrl,
    String? ruleTitle,
    bool? forceProxy,
    bool? proxied,
    bool? blocked,
  }) =>
      MediaSourceContext(
        url: url ?? this.url,
        sourceUrl: sourceUrl ?? this.sourceUrl,
        headers: headers ?? this.headers,
        audioUrl: audioUrl ?? this.audioUrl,
        ruleTitle: ruleTitle ?? this.ruleTitle,
        forceProxy: forceProxy ?? this.forceProxy,
        proxied: proxied ?? this.proxied,
        blocked: blocked ?? this.blocked,
      );
}

/// 可插拔媒体源预处理拦截器接口。
///
/// 新增流格式或协议适配只需新增实现并注册到 [MediaSourcePipeline]，无需修改播放器内核。
abstract class MediaSourceInterceptor {
  const MediaSourceInterceptor();

  String get name;

  bool supports(MediaSourceContext ctx) => true;

  Future<MediaSourceContext> transform(MediaSourceContext ctx);
}

/// 媒体源预处理管道：顺序执行拦截器，支持 `blocked` 阻断与 `isStillValid` 取消早退。
class MediaSourcePipeline {
  final List<MediaSourceInterceptor> interceptors;

  const MediaSourcePipeline(this.interceptors);

  Future<MediaSourceContext> run(
    MediaSourceContext initial, {
    bool Function()? isStillValid,
  }) async {
    var ctx = initial;
    for (final interceptor in interceptors) {
      if (ctx.blocked) return ctx;
      if (isStillValid != null && !isStillValid()) {
        return ctx.copyWith(blocked: true);
      }
      if (!interceptor.supports(ctx)) continue;
      ctx = await interceptor.transform(ctx);
      if (ctx.blocked) return ctx;
      if (isStillValid != null && !isStillValid()) {
        return ctx.copyWith(blocked: true);
      }
    }
    return ctx;
  }
}
