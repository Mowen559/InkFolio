import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../browser/hiker_browser_service.dart';
import '../network/http_client.dart';
import '../network/hybrid_cookie_bridge.dart';
import '../router/hiker_action_parser.dart';
import '../toolkits/local_credential_vault_service.dart';
import '../toolkits/netdisk_account_store.dart';
import 'hiker_web_proxy_service.dart';
import 'local_media_proxy_fast_range_helper.dart';
import 'local_media_proxy_service.dart';
import 'm3u8_cleaner_service.dart';
import 'm3u8_quality_service.dart';
import 'player_stall_watchdog.dart';

enum RecoveryStep {
  ignore,
  softwareDecodeFallback,
  noCleanM3u8Fallback,
  headlessSniffFallback,
  localProxyFallback,
  failoverTrackOrBackup,
  refreshLazyUrl,
  fail,
}

/// 单集分级自愈状态追踪器（防止无限死循环重连，同时支持跨时段 Token 刷新）
class EpisodeRecoveryTracker {
  static const int maxLazyRefreshAttempts = 2;
  static const Duration lazyRefreshCooldown = Duration(seconds: 5);

  bool hasTriedSwDecode = false;
  bool hasTriedNoCleanM3u8 = false;
  bool hasTriedSniffFallback = false;
  bool hasTriedProxyFallback = false;
  int lazyRefreshAttempts = 0;
  DateTime? _lastLazyRefreshAt;
  DateTime? _audioOnlyTrackingSince;
  Duration? _audioOnlyAnchorPosition;
  Duration _audioOnlyAdvanceElapsed = Duration.zero;
  DateTime? _swDecodeOpenedAt;

  bool canRetryLazyRefresh([DateTime? now]) {
    if (lazyRefreshAttempts >= maxLazyRefreshAttempts) return false;
    final last = _lastLazyRefreshAt;
    if (last == null) return true;
    return (now ?? DateTime.now()).difference(last) >= lazyRefreshCooldown;
  }

  void markLazyRefreshAttempted([DateTime? now]) {
    lazyRefreshAttempts++;
    _lastLazyRefreshAt = now ?? DateTime.now();
  }

  /// 重置无画面播放耗时跟踪状态（起播/切集/重载/Seek 后重新起算）
  void resetAudioOnlyHealth() {
    _audioOnlyTrackingSince = null;
    _audioOnlyAnchorPosition = null;
    _audioOnlyAdvanceElapsed = Duration.zero;
  }

  /// 标记已切换兼容软解并记录开始等待首帧的真实墙钟时刻
  void markSwDecodeStarted([DateTime? now]) {
    hasTriedSwDecode = true;
    _swDecodeOpenedAt = now ?? DateTime.now();
    resetAudioOnlyHealth();
  }

  /// 软解重载后已经历的无首帧等待时长
  Duration swDecodeNoFrameElapsed([DateTime? now]) {
    final startedAt = _swDecodeOpenedAt;
    if (!hasTriedSwDecode || startedAt == null) return Duration.zero;
    final delta = (now ?? DateTime.now()).difference(startedAt);
    return delta.isNegative ? Duration.zero : delta;
  }

  /// 累计真实连续无画面播放推进时长，忽略续播/Seek 带来的媒体时间戳跳变
  Duration recordNoVideoFrameSample({
    required bool isEligible,
    required Duration position,
    DateTime? now,
  }) {
    if (!isEligible) {
      resetAudioOnlyHealth();
      return Duration.zero;
    }
    final current = now ?? DateTime.now();
    final anchor = _audioOnlyAnchorPosition;
    final since = _audioOnlyTrackingSince;
    if (anchor == null || since == null || (position - anchor).abs() > const Duration(milliseconds: 2500)) {
      _audioOnlyTrackingSince = current;
      _audioOnlyAnchorPosition = position;
      _audioOnlyAdvanceElapsed = Duration.zero;
      return Duration.zero;
    }
    if (position > anchor) {
      final delta = current.difference(since);
      _audioOnlyAdvanceElapsed = delta.isNegative ? Duration.zero : delta;
      _audioOnlyAnchorPosition = position;
    }
    return _audioOnlyAdvanceElapsed;
  }

  void reset() {
    hasTriedSwDecode = false;
    hasTriedNoCleanM3u8 = false;
    hasTriedSniffFallback = false;
    hasTriedProxyFallback = false;
    lazyRefreshAttempts = 0;
    _lastLazyRefreshAt = null;
    _swDecodeOpenedAt = null;
    resetAudioOnlyHealth();
  }
}

/// 播放器会话 Cookie 补齐、本地代理自适应封装与分级自愈决策协调器
class PlayerRecoveryCoordinator {
  PlayerRecoveryCoordinator._();

  static final RegExp _fatalOrRecoverableErrorReg = RegExp(
    r'(?:40[0134]|410|412|429|50\d|http|timed?\s*out|timeout|end of file|eof|invalid data|failed to open|error opening|connection|socket|reset by peer|tls|ssl|handshake|certificate|protocol|demux|decoder|codec|hwdec|mediacodec|d3d11|dxva|nvdec|videotoolbox|vaapi)',
    caseSensitive: false,
  );

  static final RegExp _hardwareDecodeErrorReg = RegExp(
    r'(?:hwdec|mediacodec|d3d11|dxva2?|nvdec|videotoolbox|vaapi|vdpau|hwaccel|failed to initialize a decoder|hardware decoding)',
    caseSensitive: false,
  );

  static final RegExp _proxyRecoverableErrorReg = RegExp(
    r'(?:40[013]|412|429|50\d|tls|ssl|handshake|certificate|protocol|redirect|invalid data|demux|failed to open|error opening|connection|end of file)',
    caseSensitive: false,
  );

  /// 若当前流已出帧且收到纯字幕等非致命噪声警告，可跳过；其余网络/解复用/解码报错一律放行进入恢复流程
  static bool shouldBypassMidPlaySwallow(String errorText) {
    final trimmed = errorText.trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    if ((lower.contains('subtitle') || lower.contains('subrip') || lower.contains('ass')) &&
        !_fatalOrRecoverableErrorReg.hasMatch(lower)) {
      return false;
    }
    return _fatalOrRecoverableErrorReg.hasMatch(lower);
  }

  static bool isIgnorableStreamError(String errorText) {
    final lower = errorText.trim().toLowerCase();
    if (lower.isEmpty) return true;
    if ((lower.contains('subtitle') || lower.contains('subrip')) &&
        !_fatalOrRecoverableErrorReg.hasMatch(lower)) {
      return true;
    }
    return false;
  }

  /// 识别外挂音轨路径解析/挂载报错（如 Unix path-list 分隔符或外挂音轨打开失败），避免误杀主视频画质
  static bool isExternalAudioLoadError(String errorText) {
    final lower = errorText.trim().toLowerCase();
    if (lower.isEmpty) return false;
    return lower.contains("cannot open file 'http'") ||
        lower.contains('cannot open file "http"') ||
        lower.contains('audio-files') ||
        lower.contains('failed to open audio');
  }

  /// 判断当前是否处于健康出画推进态，防止外挂音轨/非致命错误误触发降级或覆盖「播放失败」卡片
  static bool shouldSuppressErrorForActivePlayback({
    required String errorText,
    required bool hasRenderedFirstFrame,
    required bool isPlaying,
    required bool isBuffering,
    required Duration duration,
    required DateTime? lastPositionAdvanceAt,
    bool isLiveStream = false,
    int? videoWidth,
    int? videoHeight,
    DateTime? now,
  }) {
    final hasValidDurationOrLive = duration > Duration.zero ||
        isLiveStream ||
        ((videoWidth ?? 0) > 0 && (videoHeight ?? 0) > 0);
    if (isExternalAudioLoadError(errorText) &&
        (hasRenderedFirstFrame || (isPlaying && hasValidDurationOrLive))) {
      return true;
    }
    if (!hasRenderedFirstFrame ||
        !isPlaying ||
        isBuffering ||
        !hasValidDurationOrLive ||
        lastPositionAdvanceAt == null) {
      return false;
    }
    final window = isLiveStream ? const Duration(seconds: 6) : const Duration(seconds: 3);
    return (now ?? DateTime.now()).difference(lastPositionAdvanceAt) < window;
  }

  static bool isHardwareDecodeError(String errorText) =>
      _hardwareDecodeErrorReg.hasMatch(errorText);

  static bool isProxyRecoverableError(String errorText) =>
      _proxyRecoverableErrorReg.hasMatch(errorText);

  static bool isLoopbackProxyUrl(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return false;
    final uri = Uri.tryParse(HikerActionParser.extractUrlAndHeaders(rawUrl).url.trim());
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    return host == '127.0.0.1' || host == 'localhost';
  }

  static bool isHttpUrl(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return false;
    final clean = HikerActionParser.extractUrlAndHeaders(rawUrl).url.trim().toLowerCase();
    return clean.startsWith('http://') || clean.startsWith('https://');
  }

  static final RegExp _formatErrorReg = RegExp(
    r'(?:failed to recognize file format|invalid data found)',
    caseSensitive: false,
  );

  static bool isSniffableFormatError(String errorText, String? upstreamUrl) {
    if (upstreamUrl == null || !_formatErrorReg.hasMatch(errorText)) return false;
    final clean = HikerActionParser.extractUrlAndHeaders(upstreamUrl).url.trim();
    return HikerBrowserService.needsHeadlessSniffing(clean);
  }

  /// 按优先级裁定当前报错应当进入哪一级自愈阶梯
  static RecoveryStep decideRecoveryStep({
    required String errorText,
    required String? activeUrl,
    required EpisodeRecoveryTracker tracker,
    required bool hasRemainingTracksOrBackups,
    required bool hasLazyAction,
    String? upstreamUrl,
    DateTime? now,
  }) {
    if (isIgnorableStreamError(errorText)) {
      return RecoveryStep.ignore;
    }
    if (!tracker.hasTriedSwDecode && isHardwareDecodeError(errorText)) {
      return RecoveryStep.softwareDecodeFallback;
    }
    final lowerErr = errorText.toLowerCase();
    final isTransientNetworkOrAuthError = lowerErr.contains('403') ||
        lowerErr.contains('429') ||
        lowerErr.contains('500') ||
        lowerErr.contains('502') ||
        lowerErr.contains('503') ||
        lowerErr.contains('504') ||
        lowerErr.contains('timeout') ||
        lowerErr.contains('timed out') ||
        lowerErr.contains('connection reset') ||
        lowerErr.contains('socket');
    final isCleanedM3u8Proxy = !tracker.hasTriedNoCleanM3u8 &&
        isLoopbackProxyUrl(activeUrl) &&
        !(activeUrl ?? '').contains('no_clean=1') &&
        M3u8QualityService.instance.isM3u8(upstreamUrl ?? activeUrl ?? '') &&
        !isTransientNetworkOrAuthError;
    if (isCleanedM3u8Proxy) {
      return RecoveryStep.noCleanM3u8Fallback;
    }
    if (!tracker.hasTriedSniffFallback && isSniffableFormatError(errorText, upstreamUrl ?? activeUrl)) {
      return RecoveryStep.headlessSniffFallback;
    }
    final canProxy = !tracker.hasTriedProxyFallback &&
        isHttpUrl(activeUrl) &&
        !isLoopbackProxyUrl(activeUrl);
    if (canProxy && isProxyRecoverableError(errorText)) {
      return RecoveryStep.localProxyFallback;
    }
    if (hasRemainingTracksOrBackups) {
      return RecoveryStep.failoverTrackOrBackup;
    }
    if (hasLazyAction && tracker.canRetryLazyRefresh(now)) {
      return RecoveryStep.refreshLazyUrl;
    }
    if (canProxy) {
      return RecoveryStep.localProxyFallback;
    }
    return RecoveryStep.fail;
  }

  /// 自动补齐同域会话 Cookie 与默认 User-Agent
  static Map<String, String> enrichPlaybackHeaders(
    String mediaUrl,
    Map<String, String> headers, {
    String? ruleTitle,
  }) {
    final enriched = Map<String, String>.from(headers);
    final extracted = HikerActionParser.extractUrlAndHeaders(
      mediaUrl,
      initialHeaders: enriched,
    );
    final out = <String, String>{};
    extracted.headers.forEach((k, v) {
      final safeVal = sanitizeHikerHeaderValue(v);
      if (k.trim().isNotEmpty && safeVal.isNotEmpty && isSafeHttpHeaderValue(safeVal)) {
        out[k.trim()] = safeVal;
      }
    });
    if (!out.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      out['User-Agent'] = AppHttpClient.platformDefaultUa;
    }
    final uri = Uri.tryParse(extracted.url);
    if (uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty &&
        !out.keys.any((k) => k.toLowerCase() == 'cookie')) {
      final sessionCookie = HybridCookieBridge.instance.getMergedCookieForHost(
        uri.host.toLowerCase(),
        ruleTitle: ruleTitle,
      );
      if (sessionCookie.isNotEmpty) {
        out['Cookie'] = sessionCookie;
      }
    }
    return out;
  }

  /// 判定是否为网盘/高鉴权 CDN 直链（需强制经由 LocalMediaProxyService 注入凭据与 412 自愈，避免 libmpv 直连卡死）
  static bool needsCloudProxyForUrl(String cleanUrl) {
    final uri = Uri.tryParse(cleanUrl.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return false;
    final host = uri.host.trim().toLowerCase();
    if (host.isEmpty || isLoopbackProxyUrl(cleanUrl)) return false;
    return NetdiskAccountStore.matchProviderByHost(host, includeStreamDomains: true) != null ||
        LocalCredentialVaultService.matchStreamHeadersSync(cleanUrl).isNotEmpty;
  }

  static const MethodChannel _tvboxJarChannel = MethodChannel('deepcloud/tvbox_jar');

  static bool _isPlayerOwnedProxyUri(Uri? parsed) {
    if (parsed == null || parsed.path != '/proxy') return false;
    final qp = parsed.queryParameters;
    return qp.containsKey('url') ||
        qp.containsKey('dm') ||
        (qp.containsKey('rg') && qp.containsKey('k'));
  }

  static Future<String?> resolveAndroidTvboxProxyUrl(
    String cleanUrl, {
    int? portOverride,
  }) async {
    final trimmed = cleanUrl.trim();
    if (!trimmed.toLowerCase().startsWith('proxy://')) return null;
    if (portOverride == null && (kIsWeb || !Platform.isAndroid)) return null;
    var port = portOverride ?? 0;
    if (port <= 0) {
      try {
        port = await _tvboxJarChannel.invokeMethod<int>('getProxyPort') ?? 0;
      } catch (_) {
        port = 0;
      }
    }
    if (port <= 0) return null;
    var rawRest = trimmed.substring('proxy://'.length).trim();
    while (rawRest.startsWith('/') || rawRest.startsWith('?')) {
      rawRest = rawRest.substring(1);
    }
    return rawRest.isEmpty ? 'http://127.0.0.1:$port/proxy' : 'http://127.0.0.1:$port/proxy?$rawRest';
  }

  /// 按需将命中 WebProxyRule、远程 M3U8（自动去广告清洗）或网盘鉴权流的链接包装进 LocalMediaProxyService
  static Future<({String url, Map<String, String> headers, bool proxied})>
      prepareMediaTarget(
    String rawUrl, {
    Map<String, String> headers = const {},
    String? ruleTitle,
    bool forceProxy = false,
    bool autoCleanM3u8 = true,
    int? androidTvboxProxyPortOverride,
  }) async {
    final explicitFastThreads = LocalMediaProxyFastRangeHelper.parseFastPlayThreads(rawUrl);
    final extracted = HikerActionParser.extractUrlAndHeaders(
      rawUrl,
      initialHeaders: headers,
    );
    var cleanUrl = extracted.url.trim();
    final enrichedHeaders = enrichPlaybackHeaders(
      cleanUrl,
      extracted.headers,
      ruleTitle: ruleTitle,
    );
    final resolvedTvboxProxy = await resolveAndroidTvboxProxyUrl(
      cleanUrl,
      portOverride: androidTvboxProxyPortOverride,
    );
    if (resolvedTvboxProxy != null) {
      return (url: resolvedTvboxProxy, headers: enrichedHeaders, proxied: true);
    }
    if (isLoopbackProxyUrl(cleanUrl)) {
      var targetUrl = cleanUrl;
      var ready = true;
      final parsed = Uri.tryParse(cleanUrl);
      if (_isPlayerOwnedProxyUri(parsed)) {
        var activePort = LocalMediaProxyService.instance.port;
        if (activePort <= 0) {
          try {
            activePort = await LocalMediaProxyService.instance.start();
          } catch (_) {
            ready = false;
          }
        }
        if (activePort > 0 && parsed!.port != activePort) {
          targetUrl = parsed.replace(port: activePort).toString();
        } else if (activePort <= 0) {
          ready = false;
        }
      }
      return (url: targetUrl, headers: enrichedHeaders, proxied: ready);
    }
    if (!isHttpUrl(cleanUrl)) {
      return (url: cleanUrl, headers: enrichedHeaders, proxied: false);
    }
    // 挑战域直连白名单（C 假设）：经本地代理会被 CF 挑战拦成 403，改由播放器直连并原样带上 headers
    if (LocalMediaProxyService.isDirectPlayWhitelistedHost(cleanUrl)) {
      return (url: cleanUrl, headers: enrichedHeaders, proxied: false);
    }

    final matchedRule = HikerWebProxyService.instance.matchUrl(cleanUrl);
    final parsedClean = Uri.tryParse(cleanUrl);
    final hasCustomAuthHeaders = enrichedHeaders.keys.any((k) {
      final lower = k.toLowerCase();
      return lower == 'cookie' ||
          lower == 'referer' ||
          lower == 'authorization' ||
          lower == 'origin';
    });
    final canBypassLiveProxy = !forceProxy &&
        parsedClean?.scheme == 'http' &&
        !hasCustomAuthHeaders &&
        M3u8CleanerService.instance.userAdRules.isEmpty &&
        (PlayerStallWatchdog.isLikelyLiveUrl(cleanUrl) ||
            SmartProxyPolicy.isIpLiteralHost(parsedClean?.host ?? ''));
    final isRemoteHls = autoCleanM3u8 &&
        M3u8QualityService.instance.isM3u8(cleanUrl) &&
        !cleanUrl.contains('/download-live/') &&
        !canBypassLiveProxy;
    final isCloudStream = needsCloudProxyForUrl(cleanUrl);
    final fastThreads = explicitFastThreads ?? (isCloudStream && !isRemoteHls ? 8 : null);
    final needsRuleProxy = (matchedRule != null &&
            (matchedRule.png2Ts ||
                matchedRule.headers.isNotEmpty ||
                matchedRule.rewrite.isNotEmpty)) ||
        isRemoteHls ||
        isCloudStream ||
        fastThreads != null;
    if (!forceProxy && !needsRuleProxy) {
      return (url: cleanUrl, headers: enrichedHeaders, proxied: false);
    }

    try {
      final proxyUrl = await LocalMediaProxyService.instance.buildProxyUrl(
        cleanUrl,
        extraHeaders: enrichedHeaders,
        fastThreads: fastThreads,
      );
      return (url: proxyUrl, headers: const <String, String>{}, proxied: true);
    } catch (_) {
      return (url: cleanUrl, headers: enrichedHeaders, proxied: false);
    }
  }

  /// 为 DASH 音视频分离外挂音轨（如 B 站 audioUrls）补齐防盗链头并通过本地代理封装，确保 libmpv 外挂拉流不报 403
  static Future<String?> prepareExternalAudioTarget(
    String? rawAudioUrl, {
    Map<String, String> headers = const {},
    String? ruleTitle,
  }) async {
    final trimmed = rawAudioUrl?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final extracted = HikerActionParser.extractUrlAndHeaders(
      trimmed,
      initialHeaders: headers,
    );
    final cleanUrl = extracted.url.trim();
    if (cleanUrl.isEmpty) return null;
    final alreadyProxied = isLoopbackProxyUrl(cleanUrl) && cleanUrl.contains('/proxy?');
    if (!isHttpUrl(cleanUrl) || alreadyProxied) return cleanUrl;
    final enriched = enrichPlaybackHeaders(
      cleanUrl,
      extracted.headers,
      ruleTitle: ruleTitle,
    );
    try {
      return await LocalMediaProxyService.instance.buildProxyUrl(
        cleanUrl,
        extraHeaders: enriched,
      );
    } catch (_) {
      return cleanUrl;
    }
  }
}
