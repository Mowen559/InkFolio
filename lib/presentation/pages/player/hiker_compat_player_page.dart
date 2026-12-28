import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/config/player_kernel_preferences.dart';
import '../../../core/dsl/dsl_episode_play_resolver.dart';
import '../../../core/engine/bridge/filesystem_path_resolver.dart';
import '../../../core/network/http_client.dart';
import '../../../core/network/hybrid_cookie_bridge.dart';
import '../../../core/player/hiker_compat_player_controller.dart';
import '../../../core/player/hiker_media_action.dart';
import '../../../core/router/hiker_action_parser.dart';
import '../../../core/util/app_log_sink.dart';

/// 最小可用「海阔兼容内核」播放页：
/// Android Media3 ExoPlayer 直连原始 HTTP/HLS（跳过本地代理 playlist 重写），
/// 保留基础播放/暂停/进度拖动/换集/倍速/重试。复杂高级能力仍由默认 libmpv 内核提供。
class HikerCompatPlayerPage extends StatefulWidget {
  final String videoUrl;
  final String? sourceUrl;
  final String title;
  final String? seriesTitle;
  final String? ruleTitle;
  final String? detailUrl;
  final String? detailInlineRule;
  final Map<String, dynamic>? detailExtra;
  final List<Map<String, String>>? episodes;
  final int initialEpisodeIndex;
  final Duration? initialPosition;
  final bool embeddedMode;
  final bool showEmbeddedBack;
  final VoidCallback? onEmbeddedBack;
  final VoidCallback? onEmbeddedClose;
  final ValueChanged<int>? onEpisodeChanged;

  const HikerCompatPlayerPage({
    super.key,
    required this.videoUrl,
    this.sourceUrl,
    required this.title,
    this.seriesTitle,
    this.ruleTitle,
    this.detailUrl,
    this.detailInlineRule,
    this.detailExtra,
    this.episodes,
    this.initialEpisodeIndex = 0,
    this.initialPosition,
    this.embeddedMode = false,
    this.showEmbeddedBack = true,
    this.onEmbeddedBack,
    this.onEmbeddedClose,
    this.onEpisodeChanged,
  });

  @override
  State<HikerCompatPlayerPage> createState() => _HikerCompatPlayerPageState();
}

class _HikerCompatPlayerPageState extends State<HikerCompatPlayerPage> {
  final HikerCompatPlayerController _controller = HikerCompatPlayerController();
  final Completer<void> _cancelled = Completer<void>();

  late int _currentIndex;
  int _requestSeq = 0;
  bool _loading = true;
  String? _error;
  String? _lastSeenControllerError;
  bool _retriedAuth = false;
  bool _pathHealRetried = false;
  String? _activeMediaUrl;
  Map<String, String>? _activeMediaHeaders;
  bool _autoNextTriggered = false;
  Duration _lastGoodPosition = Duration.zero;
  Duration? _pendingStartPosition;
  bool _showControls = true;
  bool _sliderDragging = false;
  double _dragValueMs = 0;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialEpisodeIndex;
    _pendingStartPosition = widget.initialPosition;
    _controller.initialize().catchError((Object e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '兼容内核初始化失败: $e';
        });
      }
    });
    _controller.addListener(_onControllerChanged);
    _scheduleHide();
    unawaited(_openCurrent(startPosition: _pendingStartPosition));
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _controller.removeListener(_onControllerChanged);
    if (!_cancelled.isCompleted) _cancelled.complete();
    unawaited(_controller.dispose());
    super.dispose();
  }

  String? get _rawUrl {
    final eps = widget.episodes;
    if (eps != null && _currentIndex >= 0 && _currentIndex < eps.length) {
      final epUrl = (eps[_currentIndex]['url'] ?? '').trim();
      if (epUrl.isNotEmpty) return epUrl;
    }
    return widget.videoUrl;
  }

  void _onControllerChanged() {
    if (!mounted) return;
    if (_controller.position > _lastGoodPosition &&
        _controller.position < _controller.duration) {
      _lastGoodPosition = _controller.position;
    }
    final err = _controller.error;
    if (err != null && err != _lastSeenControllerError) {
      _lastSeenControllerError = err;
      final status = _controller.httpStatus;
      AppLogSink.fire(
        '[HikerCompat]',
        'error url=$_activeMediaUrl status=$status code=${_controller.errorCode} message=$err',
      );
      // 凭证/播放地址过期：重新执行一次 lazy 播放规则并合并最新 Cookie 后重开
      if (!_retriedAuth && (status == 403 || status == 410)) {
        _retriedAuth = true;
        final resume = _controller.position > Duration.zero
            ? _controller.position
            : _lastGoodPosition;
        unawaited(_openCurrent(startPosition: resume, authRetry: true));
      } else if (!_pathHealRetried && status == 404) {
        // 部分规则把 /encry/ 误改写为 /decry/（或反向），CDN 返回 404；自动互换路径重试一次
        final healed = _alternateEncryDecryUrl(_activeMediaUrl);
        if (healed != null) {
          _pathHealRetried = true;
          final resume = _controller.position > Duration.zero
              ? _controller.position
              : _lastGoodPosition;
          AppLogSink.fire('[HikerCompat]', '404 path-heal url=$_activeMediaUrl -> $healed');
          unawaited(_openCurrent(
            startPosition: resume,
            overrideUrl: healed,
            overrideHeaders: _activeMediaHeaders,
          ));
        }
      }
    }
    if (_controller.completed &&
        !_autoNextTriggered &&
        widget.episodes != null &&
        _currentIndex + 1 < widget.episodes!.length) {
      _autoNextTriggered = true;
      Future<void>.delayed(const Duration(milliseconds: 700), () {
        if (mounted) _switchEpisode(_currentIndex + 1);
      });
    }
  }

  Map<String, String> _withFreshCookieHeaders(
      Map<String, String> headers, String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return headers;
    final jar = HybridCookieBridge.instance
        .getMergedCookieForHost(uri.host, ruleTitle: widget.ruleTitle);
    if (jar.isEmpty) return headers;
    String? cookieKey;
    for (final key in headers.keys) {
      if (key.toLowerCase() == 'cookie') {
        cookieKey = key;
        break;
      }
    }
    final existing = cookieKey == null ? '' : (headers[cookieKey] ?? '');
    final merged = HybridCookieBridge.mergeCookies(existing, jar);
    if (cookieKey != null) headers.remove(cookieKey);
    headers['Cookie'] = merged;
    return headers;
  }

  /// 规范化本地播放地址：支持 file:// 与 hiker://files/ 沙箱文件（如瓜刮乐本地 m3u8 清单）
  String? _normalizeLocalPlayableUrl(String candidate) {
    if (candidate.startsWith('hiker://files/')) {
      final file = FilesystemPathResolver.resolveHikerFile(candidate);
      if (file != null && file.existsSync()) return Uri.file(file.path).toString();
      return null;
    }
    final uri = Uri.tryParse(candidate);
    if (uri != null && uri.scheme.toLowerCase() == 'file') {
      return candidate;
    }
    return null;
  }

  bool _isPlayableUrl(String candidate) {
    final scheme = Uri.tryParse(candidate)?.scheme.toLowerCase();
    return scheme == 'http' ||
        scheme == 'https' ||
        scheme == 'file' ||
        candidate.startsWith('hiker://files/');
  }

  /// 404 路径自愈：/decry/ <-> /encry/ 互换（部分规则沿用旧 CDN 路径改写约定）
  String? _alternateEncryDecryUrl(String? url) {
    if (url == null || url.isEmpty) return null;
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final p = uri.path;
    String? altPath;
    if (p.contains('/decry/')) {
      altPath = p.replaceFirst('/decry/', '/encry/');
    } else if (p.contains('/encry/')) {
      altPath = p.replaceFirst('/encry/', '/decry/');
    }
    if (altPath == null || altPath == p) return null;
    return uri.replace(path: altPath).toString();
  }

  Future<({String url, Map<String, String> headers})?> _resolveMedia() async {
    final raw = (_rawUrl ?? '').trim();
    if (raw.isEmpty) {
      _error = '播放地址为空';
      return null;
    }
    final pageParams = DslEpisodePlayResolver.withEpisodeParams(
      widget.detailExtra,
      widget.episodes,
      _currentIndex,
    );
    final choices = hikerVideoChoices(raw);
    String? lastError;
    for (final choice in choices) {
      try {
        final resolved = await resolveHikerVideoSource(
          choice,
          ruleTitle: widget.ruleTitle,
          detailUrl: widget.detailUrl,
          pageParams: pageParams,
          position: _currentIndex,
          cancelled: _cancelled.future,
        ).timeout(const Duration(seconds: 28));
        for (final entry in resolved) {
          final extracted = HikerActionParser.extractUrlAndHeaders(
            entry.url,
            initialHeaders: entry.headers,
          );
          var candidate = extracted.url.trim();
          if (!_isPlayableUrl(candidate)) continue;
          final local = _normalizeLocalPlayableUrl(candidate);
          if (local != null) candidate = local;
          final scheme = Uri.tryParse(candidate)?.scheme.toLowerCase();
          if (scheme != 'http' &&
              scheme != 'https' &&
              scheme != 'file') {
            continue;
          }
          final headers = <String, String>{...extracted.headers};
          _withFreshCookieHeaders(headers, candidate);
          if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
            headers['User-Agent'] = AppHttpClient.platformDefaultUa;
          }
          return (url: candidate, headers: headers);
        }
      } catch (e) {
        lastError = e.toString();
      }
    }
    if (_isPlayableUrl(raw)) {
      var candidate = raw;
      final local = _normalizeLocalPlayableUrl(candidate);
      if (local != null) candidate = local;
      final scheme = Uri.tryParse(candidate)?.scheme.toLowerCase();
      if (scheme == 'http' || scheme == 'https' || scheme == 'file') {
        final headers = <String, String>{
          'User-Agent': AppHttpClient.platformDefaultUa,
        };
        _withFreshCookieHeaders(headers, candidate);
        return (url: candidate, headers: headers);
      }
    }
    _error = lastError ?? '兼容内核暂不支持该地址类型';
    return null;
  }

  Future<void> _openCurrent({
    Duration? startPosition,
    bool authRetry = false,
    String? overrideUrl,
    Map<String, String>? overrideHeaders,
  }) async {
    final reqId = ++_requestSeq;
    if (mounted) {
      setState(() {
        _loading = true;
        if (!authRetry && overrideUrl == null) _error = null;
      });
    }
    final ({String url, Map<String, String> headers})? media;
    if (overrideUrl != null) {
      media = (
        url: overrideUrl,
        headers: <String, String>{
          ...?overrideHeaders,
        },
      );
    } else {
      media = await _resolveMedia();
    }
    if (!mounted || reqId != _requestSeq) return;
    if (media == null) {
      setState(() {
        _loading = false;
        _error ??= '未能解析出有效播放地址';
      });
      return;
    }
    _activeMediaUrl = media.url;
    _activeMediaHeaders = media.headers;
    AppLogSink.fire(
      '[HikerCompat]',
      'open url=${media.url} headers=${media.headers.keys.toList()} '
          'startMs=${(startPosition ?? Duration.zero).inMilliseconds}',
    );
    try {
      await _controller.open(
        media.url,
        media.headers,
        startPosition: startPosition ?? Duration.zero,
        autoPlay: true,
      );
      if (!mounted || reqId != _requestSeq) return;
      setState(() {
        _loading = false;
        _error = null;
        _lastSeenControllerError = null;
      });
    } catch (e) {
      AppLogSink.fire('[HikerCompat]', 'open-failed url=${media.url} err=$e');
      if (!mounted || reqId != _requestSeq) return;
      setState(() {
        _loading = false;
        _error = '打开播放器失败: $e';
      });
    }
  }

  void _switchEpisode(int index) {
    final eps = widget.episodes;
    if (eps == null || index < 0 || index >= eps.length) return;
    setState(() {
      _currentIndex = index;
      _retriedAuth = false;
      _pathHealRetried = false;
      _autoNextTriggered = false;
      _lastGoodPosition = Duration.zero;
      _lastSeenControllerError = null;
      _error = null;
      _loading = true;
    });
    widget.onEpisodeChanged?.call(index);
    unawaited(_openCurrent(startPosition: Duration.zero));
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (!_showControls) return;
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && !_sliderDragging) {
        setState(() => _showControls = false);
      }
    });
  }

  Future<void> _togglePlayPause() async {
    if (_controller.error != null) {
      await _openCurrent(startPosition: _lastGoodPosition);
      return;
    }
    if (_controller.isPlaying) {
      await _controller.pause();
    } else {
      if (_controller.completed &&
          _controller.position >= _controller.duration) {
        await _controller.seek(Duration.zero);
      }
      await _controller.play();
    }
    _scheduleHide();
  }

  String _fmt(Duration d) {
    final total = d.inSeconds < 0 ? 0 : d.inSeconds;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  void _handleBack() {
    if (widget.embeddedMode) {
      if (widget.showEmbeddedBack) {
        if (widget.onEmbeddedBack != null) {
          widget.onEmbeddedBack!.call();
        } else {
          Navigator.of(context).maybePop();
        }
      }
      return;
    }
    Navigator.of(context).maybePop();
  }

  Widget _buildStage(BuildContext context) {
    final ratio = (_controller.videoWidth > 0 && _controller.videoHeight > 0)
        ? _controller.videoWidth / _controller.videoHeight
        : 16 / 9;
    final textureId = _controller.textureId;
    if (textureId == null) {
      return const ColoredBox(
        color: Colors.black,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: AspectRatio(
          aspectRatio: ratio,
          child: Texture(textureId: textureId),
        ),
      ),
    );
  }

  Widget _buildOverlay(BuildContext context) {
    final c = _controller;
    final durationMs = c.duration.inMilliseconds;
    final maxMs = durationMs > 0 ? durationMs.toDouble() : 1.0;
    final liveMs = _sliderDragging
        ? _dragValueMs
        : c.position.inMilliseconds.toDouble().clamp(0.0, maxMs);
    final displayPos = Duration(milliseconds: liveMs.round());
    final error = _error ?? c.error;
    final eps = widget.episodes;
    final hasPrev = eps != null && _currentIndex > 0;
    final hasNext = eps != null && _currentIndex + 1 < eps.length;

    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            setState(() => _showControls = !_showControls);
            if (_showControls) _scheduleHide();
          },
          child: const SizedBox.expand(),
        ),
        if (_loading || c.isBuffering)
          const Center(
            child: CircularProgressIndicator(color: Colors.white),
          ),
        if (error != null)
          Center(
            child: Container(
              margin: const EdgeInsets.all(24),
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.82),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline,
                      color: Colors.orangeAccent, size: 36),
                  const SizedBox(height: 10),
                  Text(
                    error,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    children: [
                      FilledButton(
                        onPressed: () =>
                            _openCurrent(startPosition: _lastGoodPosition),
                        child: const Text('重试'),
                      ),
                      OutlinedButton(
                        onPressed: () {
                          PlayerKernelPreferences.instance
                              .setHikerCompatEnabled(false);
                        },
                        child: const Text('切回默认内核'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (_showControls || c.isBuffering)
          IgnorePointer(
            ignoring: !_showControls,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 180),
              opacity: _showControls ? 1 : 0,
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x99000000),
                      Color(0x00000000),
                      Color(0x00000000),
                      Color(0xB3000000),
                    ],
                    stops: [0.0, 0.22, 0.68, 1.0],
                  ),
                ),
                child: SafeArea(
                  child: Column(
                    children: [
                      Row(
                        children: [
                          IconButton(
                            tooltip: '返回',
                            color: Colors.white,
                            icon: const Icon(Icons.arrow_back_rounded),
                            onPressed: _handleBack,
                          ),
                          Expanded(
                            child: Text(
                              widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Container(
                            margin: const EdgeInsets.only(right: 10),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Text(
                              '海阔兼容内核',
                              style: TextStyle(
                                  color: Colors.white70, fontSize: 11),
                            ),
                          ),
                          if (widget.embeddedMode &&
                              widget.onEmbeddedClose != null)
                            IconButton(
                              tooltip: '关闭',
                              color: Colors.white,
                              icon: const Icon(Icons.close_rounded),
                              onPressed: widget.onEmbeddedClose,
                            ),
                        ],
                      ),
                      const Spacer(),
                      if (error == null)
                        IconButton(
                          iconSize: 58,
                          color: Colors.white,
                          onPressed: _togglePlayPause,
                          icon: Icon(
                            c.isPlaying
                                ? Icons.pause_circle_filled_rounded
                                : Icons.play_circle_filled_rounded,
                          ),
                        ),
                      const Spacer(),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: '上一集',
                              color: hasPrev ? Colors.white : Colors.white24,
                              onPressed: hasPrev
                                  ? () => _switchEpisode(_currentIndex - 1)
                                  : null,
                              icon: const Icon(Icons.skip_previous_rounded),
                            ),
                            Expanded(
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 3,
                                  thumbShape: const RoundSliderThumbShape(
                                      enabledThumbRadius: 6),
                                  overlayShape: const RoundSliderOverlayShape(
                                      overlayRadius: 14),
                                ),
                                child: Slider(
                                  value: liveMs,
                                  min: 0,
                                  max: maxMs,
                                  activeColor:
                                      Theme.of(context).colorScheme.primary,
                                  inactiveColor: Colors.white24,
                                  onChangeStart: (v) {
                                    setState(() {
                                      _sliderDragging = true;
                                      _dragValueMs = v;
                                      _showControls = true;
                                    });
                                    _hideTimer?.cancel();
                                  },
                                  onChanged: (v) {
                                    setState(() => _dragValueMs = v);
                                  },
                                  onChangeEnd: (v) {
                                    setState(() {
                                      _sliderDragging = false;
                                      _dragValueMs = v;
                                    });
                                    unawaited(_controller.seek(
                                        Duration(milliseconds: v.round())));
                                    _scheduleHide();
                                  },
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: '下一集',
                              color: hasNext ? Colors.white : Colors.white24,
                              onPressed: hasNext
                                  ? () => _switchEpisode(_currentIndex + 1)
                                  : null,
                              icon: const Icon(Icons.skip_next_rounded),
                            ),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 6),
                              child: Text(
                                '${_fmt(displayPos)} / ${_fmt(c.duration)}',
                                style: const TextStyle(
                                    color: Colors.white70, fontSize: 12),
                              ),
                            ),
                            IconButton(
                              tooltip: '倍速',
                              color: Colors.white,
                              onPressed: () {
                                const rates = [1.0, 1.25, 1.5, 2.0, 0.75];
                                final idx = rates.indexOf(c.speed);
                                final next = rates[(idx + 1) % rates.length];
                                unawaited(_controller.setSpeed(next));
                                _scheduleHide();
                              },
                              icon: Text(
                                '${c.speed}x',
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final content = PopScope(
      canPop: widget.embeddedMode ? !widget.showEmbeddedBack : true,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.embeddedMode) _handleBack();
      },
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => Stack(
          fit: StackFit.expand,
          children: [
            _buildStage(context),
            _buildOverlay(context),
          ],
        ),
      ),
    );
    if (widget.embeddedMode) {
      return ColoredBox(color: Colors.black, child: content);
    }
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(child: content),
    );
  }
}
