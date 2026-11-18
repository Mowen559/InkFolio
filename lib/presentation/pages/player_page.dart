import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../core/device/device_profile.dart';
import '../../core/database/app_database.dart';
import '../../core/network/http_client.dart';
import '../../core/player/m3u8_quality_service.dart';
import '../../core/player/player_config.dart';
import '../../core/player/video_fast_loader_service.dart';
import '../../core/player/danmaku_service.dart';
import '../../core/sync/cloud_handoff_service.dart';
import '../../core/player/video_pip_manager.dart';
import '../components/danmaku_view.dart';
import '../components/hiker_rich_text.dart';
import '../../core/player/hiker_media_action.dart';
import '../../core/router/hiker_action_parser.dart';
import '../../core/download/download_service.dart';
import 'player/player_state_views.dart';
import 'player/player_settings_sheets.dart';
import 'player/player_top_bar.dart';
import 'player/player_bottom_bar.dart';
import 'player/player_gesture_detector.dart';
import 'player/player_episode_drawer.dart';
import 'player/player_keyboard_controller.dart';
import 'player/player_download_manager.dart';
import 'player/player_resume_controller.dart';
import 'player/player_track_controller.dart';
import 'player/player_viewport_overlay.dart';

/// 移动端与电视端全功能流媒体大舞台 (遵循规范 6.3 码率置顶与弹幕双擎网关)
class PlayerPage extends StatefulWidget {
  final String videoUrl;
  final String title;
  final String? ruleTitle;
  final String? detailUrl;
  final List<Map<String, String>>? episodes;
  final int initialEpisodeIndex;
  final Duration? initialPosition;
  final VideoPipSession? restoredSession;

  const PlayerPage({
    super.key,
    required this.videoUrl,
    required this.title,
    this.ruleTitle,
    this.detailUrl,
    this.episodes,
    this.initialEpisodeIndex = 0,
    this.initialPosition,
    this.restoredSession,
  });

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late final Player _player;
  late final VideoController _controller;
  bool _isInitialized = false;

  // 断点续播与进度同步守护锁 (规范 6.3: 规避未加载就绪提前跳转与 0 秒历史冲刷覆写)
  Duration? _pendingResumePosition;
  bool _isResumePending = false;
  bool _hasAppliedResume = false;
  bool _isSeekingResume = false;

  // 控制栏显示与锁屏状态
  bool _showControls = true;
  bool _isLocked = false;
  Timer? _hideControlsTimer;

  // 快捷浮层与手势状态
  String? _osdPrompt;
  IconData? _osdIcon;
  Timer? _osdTimer;

  // 播放状态与参数
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _isPlaying = true;
  double _playbackRate = 1.0;
  BoxFit _fitMode = BoxFit.contain;

  // 亮度和音量手势
  double _brightness = 0.5; // 0.0 ~ 1.0
  double _volume = 80.0;     // 0 ~ 100
  double _volumeBeforeMute = 80.0;
  bool _isMuted = false;


  // 剧集选集
  late int _currentEpIndex;
  int _currentBackupIndex = 0;
  bool _showEpisodeDrawer = false;
  bool _isEpisodesReversed = false;
  int _episodeRangeIndex = 0;
  static const int _episodePageSize = 50;
  bool _dismissAutoNext = false;

  // 剧集批量离线下载 (对齐 Electron BatchDownloadDialog)
  bool _isBatchDownloadMode = false;
  final Set<int> _selectedDownloadIndices = {};
  Map<String, String> _downloadStatusMap = {};
  bool _isEnqueueingBatch = false;

  // M3U8 Master 码率感知与画质列表 (规范 6.3)
  List<M3u8Track> _m3u8Tracks = [];
  M3u8Track? _currentTrack;
  Map<String, String> _currentHeaders = {};
  final Set<String> _failedTrackUrls = {};
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  bool _listenersAttached = false;
  bool _isBuffering = false;
  Duration _bufferPosition = Duration.zero;
  String? _playbackError;
  String? _resolvedPlayUrl;
  Completer<void>? _episodeRequest;
  bool _resolvingSource = false;
  bool _recoveringPlayback = false;
  bool _hasRetriedLazyResolve = false;

  // 弹弹play 弹幕双擎 (规范 6.3)
  List<DanmakuItem> _danmakuList = [];
  bool _danmakuEnabled = true;
  double _danmakuOpacity = 0.85;
  double _danmakuFontSize = 15.0;

  final FocusNode _keyboardFocusNode = FocusNode();
  static const MethodChannel _windowChannel = MethodChannel('deepcloud/window');
  bool _isFullscreen = false;
  bool _handedOffToPip = false;
  bool _inSystemPip = false;
  bool _systemPipSupported = false;

  @override
  void initState() {
    super.initState();
    _currentEpIndex = widget.initialEpisodeIndex;

    // 默认支持横竖屏自适应切换
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
      DeviceOrientation.portraitUp,
    ]);

    VideoPipManager.instance.ensureChannelInitialized();
    VideoPipManager.instance.isInSystemPip.addListener(_onSystemPipChanged);
    _inSystemPip = VideoPipManager.instance.isInSystemPip.value;
    VideoPipManager.instance.setAutoPipOnLeave(true);
    VideoPipManager.instance.isSystemPipSupported().then((supported) {
      if (mounted) setState(() => _systemPipSupported = supported);
    });

    if (!kIsWeb && Platform.isAndroid) {
      _windowChannel.invokeMethod<double>('getBrightness').then((val) {
        if (val != null && val >= 0.01 && mounted) {
          setState(() => _brightness = val.clamp(0.01, 1.0));
        }
      }).catchError((_) {});
    }

    final restored = widget.restoredSession;
    if (restored != null) {
      _player = restored.player;
      _controller = restored.controller;
      _currentEpIndex = restored.currentEpIndex;
      _m3u8Tracks = List<M3u8Track>.from(restored.m3u8Tracks);
      _currentTrack = restored.currentTrack;
      _currentHeaders = Map<String, String>.from(restored.currentHeaders);
      _playbackRate = restored.playbackRate;
      _danmakuList = List<DanmakuItem>.from(restored.danmakuList);
      _danmakuEnabled = restored.danmakuEnabled;
      _resolvedPlayUrl = restored.resolvedPlayUrl;
      _position = _player.state.position;
      _duration = _player.state.duration;
      _isPlaying = _player.state.playing;
      _isInitialized = true;
      _episodeRequest = Completer<void>();
      _attachPlayerListeners();
      _startHideTimer();
    } else {
      VideoPipManager.instance.closePip();
      _player = Player(
        configuration: buildDeepCloudPlayerConfiguration(
          title: widget.title.isNotEmpty ? widget.title : 'DeepCloud Player',
        ),
      );
      unawaited(configurePlayerDirectAndUa(_player));
      _controller = VideoController(_player);

      _initPlayer(widget.videoUrl);
      _loadDanmaku();
    }
  }

  void _onSystemPipChanged() {
    if (mounted) {
      setState(() => _inSystemPip = VideoPipManager.instance.isInSystemPip.value);
    }
  }

  /// 校验流媒体元数据是否真正加载就绪，并精准完成断点对齐与解除保护锁 (规范 6.3)
  void _checkAndApplyResumeIfReady() {
    PlayerResumeController.checkAndApplyResumeIfReady(
      isResumePending: _isResumePending,
      hasAppliedResume: _hasAppliedResume,
      isSeekingResume: _isSeekingResume,
      pendingResumePosition: _pendingResumePosition,
      position: _position,
      duration: _duration,
      player: _player,
      isMounted: mounted,
      updateState: (pending, applied, seeking) {
        if (mounted) {
          setState(() {
            _isResumePending = pending;
            _hasAppliedResume = applied;
            _isSeekingResume = seeking;
          });
        }
      },
      showOsd: (text, icon) => _showOsd(text: text, icon: icon),
    );
  }

  void _attachPlayerListeners() {
    if (_listenersAttached) return;
    _listenersAttached = true;
    int lastSavedSec = 0;
    _subscriptions.add(
      _player.stream.position.listen((pos) {
        if (mounted) {
          // 断点恢复防冲刷铁律：若处于恢复中且目标点在 3 秒后，当前底层回报 0~2 秒伪帧一律过滤，绝不冲刷 UI 也不覆写数据库
          if (_isResumePending && _pendingResumePosition != null) {
            final targetSec = _pendingResumePosition!.inSeconds;
            if (pos.inSeconds < targetSec - 3) {
              _checkAndApplyResumeIfReady();
              return;
            } else {
              _isResumePending = false;
              _hasAppliedResume = true;
              _isSeekingResume = false;
              _showOsd(
                text: '已自动恢复到上次播放位置 ${_formatDuration(_pendingResumePosition!)}',
                icon: Icons.history_rounded,
              );
            }
          }
          setState(() => _position = pos);
          _checkAndApplyResumeIfReady();
          if (!_isResumePending && (pos.inSeconds - lastSavedSec).abs() >= 5 && _duration.inSeconds > 0) {
            lastSavedSec = pos.inSeconds;
            _recordHistoryQuietly();
          }
        }
      }),
    );

    _subscriptions.add(
      _player.stream.duration.listen((dur) {
        if (mounted) {
          setState(() => _duration = dur);
          _checkAndApplyResumeIfReady();
        }
      }),
    );

    _subscriptions.add(
      _player.stream.buffer.listen((buf) {
        if (mounted) setState(() => _bufferPosition = buf);
      }),
    );

    _subscriptions.add(
      _player.stream.buffering.listen((buffering) {
        if (mounted) setState(() => _isBuffering = buffering);
      }),
    );

    _subscriptions.add(
      _player.stream.completed.listen((completed) {
        if (completed && mounted && !_resolvingSource && !_dismissAutoNext) {
          _handleAutoPlayNext();
        }
      }),
    );

    _subscriptions.add(
      _player.stream.error.listen((err) async {
        final request = _episodeRequest;
        if (_resolvingSource || _recoveringPlayback || request == null) return;
        // 若当前处于正常播放状态且已产生有效播放进度，过滤非致命 demux / 音轨毛刺警告
        if (_isPlaying && _duration > Duration.zero && _position.inSeconds > 0) {
          debugPrint('[PlayerPage] 过滤非致命播放流警告，当前正在正常播放: $err');
          return;
        }
        _recoveringPlayback = true;
        try {
          debugPrint('[PlayerPage] 播放流异常: $err');
          // 平滑阶梯退避 (300ms)，避免底层播放器短时间内高频向 CDN 发起并发冲撞触发 Anti-Burst 403 拦截
          await Future.delayed(const Duration(milliseconds: 300));
          if (!_isCurrentEpisode(request)) return;

          // 1. 若当前播放源带有 lazyRule 或选集脚本，且尚未自愈重试过，优先重新解析刷新防盗链 Token (对齐海阔 Android 原生)
          if (!_hasRetriedLazyResolve) {
            final healed = await _trySelfHealWithFreshLazyUrl();
            if (healed) return;
          }

          final failed = !(await _tryFailoverToBackup());
          if (failed && _isCurrentEpisode(request)) {
            setState(() {
              _isBuffering = false;
              _isInitialized = true;
              _playbackError = _formatPlaybackError(err.toString(), _resolvedPlayUrl);
            });
          }
        } finally {
          if (_isCurrentEpisode(request)) _recoveringPlayback = false;
        }
      }),
    );

    _subscriptions.add(
      _player.stream.playing.listen((playing) {
        if (mounted) {
          setState(() {
            _isPlaying = playing;
            if (playing) _playbackError = null;
          });
          if (!playing) {
            _hideControlsTimer?.cancel();
          } else if (_showControls) {
            _startHideTimer();
          }
        }
      }),
    );
  }

  bool _isCurrentEpisode(Completer<void> request) =>
      mounted && identical(_episodeRequest, request) && !request.isCompleted;

  Future<List<M3u8Track>> _resolveTrack(M3u8Track track, Completer<void> request) async {
    try {
      final choices = await resolveHikerVideoSource(
        HikerPlaybackEntry(label: track.label, url: track.url, headers: track.headers),
        ruleTitle: widget.ruleTitle,
        detailUrl: widget.detailUrl,
        position: _currentEpIndex,
        cancelled: request.future,
      );
      if (!_isCurrentEpisode(request)) return [];
      return choices.map((source) {
        final headers = {...source.headers};
        if (!headers.keys.any((key) => key.toLowerCase() == 'user-agent')) {
          headers['User-Agent'] = AppHttpClient.platformDefaultUa;
        }
        return M3u8Track(
          label: source.label, url: source.url, bandwidth: track.bandwidth,
          resolution: track.resolution, isDefault: track.isDefault,
          headers: headers,
        );
      }).toList();
    } catch (error) {
      if (_isCurrentEpisode(request)) {
        debugPrint('[PlayerPage] 线路解析异常: ${error.runtimeType}');
      }
      return [];
    }
  }

  Future<void> _initPlayer(String targetUrl, {Duration? inheritPosition}) async {
    _episodeRequest?.complete();
    final request = _episodeRequest = Completer<void>();
    _resolvingSource = true;
    _recoveringPlayback = false;
    _resolvedPlayUrl = null;
    _isSeekingResume = false;
    if (!mounted) return;
    setState(() {
      _playbackError = null;
      _isBuffering = true;
      _bufferPosition = Duration.zero;
    });
    _attachPlayerListeners();
    if (_player.state.playlist.medias.isNotEmpty) await _player.stop();
    if (!_isCurrentEpisode(request)) return;

    final entries = hikerVideoChoices(targetUrl.trim());
    var tracks = List<M3u8Track>.generate(entries.length, (index) {
      final source = entries[index];
      return M3u8Track(
        label: source.label, url: source.rawUrl ?? source.url,
        bandwidth: 0, isDefault: index == 0, headers: source.headers,
      );
    });
    _failedTrackUrls.clear();
    _currentTrack = null;
    _currentHeaders = {};
    if (tracks.length > 1 && tracks.every((track) =>
        !needsHikerVideoResolution(track.url))) {
      final normalized = <M3u8Track>[];
      for (final track in tracks) {
        normalized.addAll(await _resolveTrack(track, request));
        if (!_isCurrentEpisode(request)) return;
      }
      tracks = normalized;
      if (tracks.length > 1) {
        final first = await VideoFastLoaderService.instance.raceFastestTrack(tracks);
        if (!_isCurrentEpisode(request)) return;
        tracks = [first, ...tracks.where((track) => !identical(track, first))];
      }
    }
    _m3u8Tracks = tracks;
    for (final track in List<M3u8Track>.of(tracks)) {
      final resolved = await _resolveTrack(track, request);
      if (!_isCurrentEpisode(request)) return;
      if (resolved.isEmpty) {
        _failedTrackUrls.add(track.url);
        continue;
      }
      final index = _m3u8Tracks.indexOf(track);
      _m3u8Tracks.replaceRange(index, index + 1, resolved);
      _currentTrack = resolved.first;
      _currentHeaders = resolved.first.headers;
      break;
    }

    final current = _currentTrack;
    if (current == null) {
      _resolvingSource = false;
      setState(() {
        _isBuffering = false;
        _isInitialized = true;
        _playbackError = '未能解析出有效播放地址';
      });
      return;
    }
    var cleanUrl = current.url;

    final bool isSensitiveAuth = VideoFastLoaderService.hasSensitiveAuthToken(cleanUrl);
    // 仅在非敏感短效 Token 且未解析出多画质时才进行前置探测，杜绝消耗一次性 auth_key 导致 403
    if (!isSensitiveAuth && _m3u8Tracks.length <= 1 && M3u8QualityService.instance.isM3u8(cleanUrl)) {
      final tracks = await M3u8QualityService.instance.fetchAndAnalyze(
        cleanUrl,
        headers: _currentHeaders,
      );
      if (!_isCurrentEpisode(request)) return;
      if (tracks.isNotEmpty) {
        _m3u8Tracks = tracks
            .map((t) => M3u8Track(
                  label: t.label,
                  url: t.url,
                  bandwidth: t.bandwidth,
                  resolution: t.resolution,
                  isDefault: t.isDefault,
                  headers: t.headers.isNotEmpty ? t.headers : _currentHeaders,
                ))
            .toList();
        _currentTrack = _m3u8Tracks.firstWhere((t) => t.isDefault, orElse: () => _m3u8Tracks.first);
        cleanUrl = _currentTrack!.url;
      }
    }

    // 本地 file:// 路径标准化，兼容 Windows/Android libmpv 直接打开
    String openTarget = cleanUrl.trim();
    _resolvedPlayUrl = openTarget;
    if (openTarget.startsWith('file://')) {
      try {
        final uri = Uri.parse(openTarget);
        if (uri.scheme == 'file' && uri.authority.isEmpty) {
          openTarget = uri.toFilePath(windows: Platform.isWindows);
        } else {
          openTarget = openTarget.replaceFirst(RegExp(r'^file://+'), '');
        }
      } catch (_) {
        openTarget = openTarget.replaceFirst(RegExp(r'^file://+'), '');
      }
    }

    // 触发前序分片多线程预热，建立 CDN Keep-Alive 连接加速起播
    if (openTarget.startsWith('http://') || openTarget.startsWith('https://')) {
      if (openTarget.contains('.m3u8') || openTarget.contains('/hls/')) {
        unawaited(VideoFastLoaderService.instance.prewarmM3u8Segments(
          openTarget,
          headers: _currentHeaders.isNotEmpty ? _currentHeaders : null,
        ));
      }
    }

    // 前置异步查询历史进度并设定保护锁与原生起播偏移 (规范 6.3)
    int? savedProgress;
    try {
      if (inheritPosition != null && inheritPosition > Duration.zero) {
        savedProgress = inheritPosition.inSeconds;
      } else if (_currentEpIndex == widget.initialEpisodeIndex &&
          widget.initialPosition != null && widget.initialPosition! > Duration.zero) {
        savedProgress = widget.initialPosition!.inSeconds;
      } else {
        final currentEpTitle = widget.episodes != null && _currentEpIndex < widget.episodes!.length
            ? widget.episodes![_currentEpIndex]['title']
            : null;
        savedProgress = await AppDatabase.instance.getPlaybackProgress(
          targetUrl,
          detailUrl: widget.detailUrl,
          episodeTitle: currentEpTitle,
        );
      }
    } catch (e) {
      debugPrint('[PlayerPage] 查询历史播放进度异常: $e');
    }

    if (!_isCurrentEpisode(request)) return;
    if (savedProgress != null && savedProgress > 3) {
      _pendingResumePosition = Duration(seconds: savedProgress);
      _isResumePending = true;
      _hasAppliedResume = false;
    } else {
      _pendingResumePosition = null;
      _isResumePending = false;
      _hasAppliedResume = false;
    }

    await configurePlayerDirectAndUa(
      _player,
      userAgent: _currentHeaders['User-Agent'] ?? _currentHeaders['user-agent'],
    );

    if (!_isCurrentEpisode(request)) return;
    _resolvingSource = false;

    // 核心重构：将断点进度直接通过 Media(start: ...) 注入底层 mpv 引擎
    // 杜绝因视频未加载出元数据就盲目 seek 导致失败或 0 秒覆写历史 (规范 6.3)
    await _player.open(
      Media(
        openTarget,
        httpHeaders: _currentHeaders.isNotEmpty ? _currentHeaders : null,
        start: _pendingResumePosition,
      ),
    );
    if (!_isCurrentEpisode(request)) return;
    await _player.setRate(_playbackRate);
    if (!_isCurrentEpisode(request)) return;

    // 若视频元数据已瞬时加载就绪，立即执行就绪核验
    if (_duration > Duration.zero) {
      _checkAndApplyResumeIfReady();
    }

    if (mounted) {
      setState(() => _isInitialized = true);
      _startHideTimer();
    }
  }

  /// 后台静默加载弹幕 (Weeblify 镜像优先 + 官方签名通道热备)
  Future<void> _loadDanmaku() async {
    final episodeIndex = _currentEpIndex;
    final epTitle = widget.episodes != null && _currentEpIndex < widget.episodes!.length
        ? widget.episodes![_currentEpIndex]['title'] ?? widget.title
        : widget.title;

    final danmakus = await DanmakuService.instance.fetchDanmaku(
      seriesTitle: widget.title,
      episodeTitle: epTitle,
    );

    if (mounted && episodeIndex == _currentEpIndex && danmakus.isNotEmpty) {
      setState(() => _danmakuList = danmakus);
      _showOsd(text: '已装载 ${danmakus.length} 条弹幕', icon: Icons.comment);
    }
  }

  void _switchTrack(M3u8Track track) async {
    final request = _episodeRequest;
    if (request == null || _currentTrack?.url == track.url) return;
    _showOsd(text: '切换至: ${track.label}', icon: Icons.high_quality);
    if (!await _openAlternateTrack(track, request) && _isCurrentEpisode(request)) {
      _showOsd(text: '当前线路未能解析出播放地址', icon: Icons.warning_amber);
    }
  }

  Future<bool> _openAlternateTrack(M3u8Track track, Completer<void> request) async {
    _resolvingSource = true;
    final tracks = await _resolveTrack(track, request);
    if (!_isCurrentEpisode(request)) return false;
    if (tracks.isEmpty) {
      _resolvingSource = false;
      return false;
    }
    final resolved = tracks.first;
    final curPos = _position;
    final idx = _m3u8Tracks.indexOf(track);
    if (idx >= 0) _m3u8Tracks.replaceRange(idx, idx + 1, tracks);
    _currentHeaders = resolved.headers;
    _resolvedPlayUrl = resolved.url;
    setState(() {
      _currentTrack = resolved;
      if (curPos > Duration.zero) {
        _pendingResumePosition = curPos;
        _isResumePending = true;
        _hasAppliedResume = false;
      }
    });
    await configurePlayerDirectAndUa(_player,
      userAgent: _currentHeaders['User-Agent'] ?? _currentHeaders['user-agent']);
    if (!_isCurrentEpisode(request)) return false;
    _resolvingSource = false;
    await _player.open(Media(
      resolved.url, httpHeaders: resolved.headers,
      start: curPos > Duration.zero ? curPos : null,
    ));
    if (!_isCurrentEpisode(request)) return false;
    if (_duration > Duration.zero) _checkAndApplyResumeIfReady();
    return true;
  }

  void _startHideTimer([Duration duration = const Duration(seconds: 5)]) {
    _hideControlsTimer?.cancel();
    if (!_isPlaying || _showEpisodeDrawer) {
      return;
    }
    _hideControlsTimer = Timer(duration, () {
      if (mounted && _isPlaying && !_showEpisodeDrawer) {
        setState(() => _showControls = false);
      }
    });
  }

  DateTime _lastToggleTime = DateTime.fromMillisecondsSinceEpoch(0);
  void _toggleControls() {
    final now = DateTime.now();
    if (now.difference(_lastToggleTime).inMilliseconds < 250) return;
    _lastToggleTime = now;

    if (_showEpisodeDrawer) {
      setState(() => _showEpisodeDrawer = false);
      _startHideTimer();
      return;
    }
    if (_isLocked) {
      setState(() => _showControls = !_showControls);
      return;
    }
    setState(() => _showControls = !_showControls);
    if (_showControls) {
      _startHideTimer();
    } else {
      _hideControlsTimer?.cancel();
    }
  }

  void _showOsd({required String text, IconData? icon}) {
    setState(() {
      _osdPrompt = text;
      _osdIcon = icon;
    });
    _osdTimer?.cancel();
    _osdTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) {
        setState(() {
          _osdPrompt = null;
          _osdIcon = null;
        });
      }
    });
  }

  /// 视频播放完毕自动无缝连播下一集
  void _handleAutoPlayNext() {
    PlayerResumeController.handleAutoPlayNext(
      episodes: widget.episodes,
      currentEpIndex: _currentEpIndex,
      onSwitchEpisode: _switchEpisode,
      showOsd: (text, icon) => _showOsd(text: text, icon: icon),
    );
  }

  /// 静默增量记录断点历史 (规范 6.3: 处于断点恢复就绪对齐期间严禁写入，避免 0 秒覆写)
  void _recordHistoryQuietly() {
    PlayerResumeController.recordHistoryQuietly(
      isResumePending: _isResumePending,
      pendingResumePosition: _pendingResumePosition,
      position: _position,
      duration: _duration,
      detailUrl: widget.detailUrl,
      seriesTitle: widget.title,
      ruleTitle: widget.ruleTitle,
      currentVideoUrl: _currentTrack?.url ?? widget.videoUrl,
      episodes: widget.episodes,
      currentEpIndex: _currentEpIndex,
    );
  }

  /// 弹幕设置浮层 (字号、透明度、开关)
  void _showDanmakuSettingsSheet() {
    PlayerSettingsSheets.showDanmakuSettings(
      context: context,
      danmakuEnabled: _danmakuEnabled,
      fontSize: _danmakuFontSize,
      opacity: _danmakuOpacity,
      onEnabledChanged: (val) => setState(() => _danmakuEnabled = val),
      onFontSizeChanged: (val) => setState(() => _danmakuFontSize = val),
      onOpacityChanged: (val) => setState(() => _danmakuOpacity = val),
    );
  }

  /// 播放器小屏更多设置浮层 (清晰度、倍速、比例、画中画、弹幕偏好、离线下载)
  void _showPlayerMoreSettingsSheet(BuildContext context) {
    PlayerSettingsSheets.showPlayerMoreSettings(
      context: context,
      m3u8Tracks: _m3u8Tracks,
      currentTrack: _currentTrack,
      playbackRate: _playbackRate,
      fitMode: _fitMode,
      systemPipSupported: _systemPipSupported,
      onOpenDownload: () => _handleDownloadAction(context),
      onSelectTrack: _switchTrack,
      onSelectPlaybackRate: (rate) {
        setState(() => _playbackRate = rate);
        _player.setRate(rate);
        _showOsd(text: '${rate}x 倍速', icon: Icons.speed);
      },
      onSelectFitMode: (fit) => setState(() => _fitMode = fit),
      onOpenDanmakuSettings: _showDanmakuSettingsSheet,
      onEnterInAppPip: _enterInAppMiniWindow,
      onEnterSystemPip: () => VideoPipManager.instance.enterSystemPip(),
    );
  }

  /// 遭遇播放流受阻 (如 403 / auth_key 过期) 时，自动重新求值 lazyRule 刷新凭据 (对齐海阔 Android 原生脱机自愈规范)
  Future<bool> _trySelfHealWithFreshLazyUrl() => PlayerTrackController.trySelfHealWithFreshLazyUrl(
        hasRetriedLazyResolve: _hasRetriedLazyResolve,
        ruleTitle: widget.ruleTitle,
        detailUrl: widget.detailUrl,
        episodes: widget.episodes,
        currentEpIndex: _currentEpIndex,
        defaultVideoUrl: widget.videoUrl,
        currentTrack: _currentTrack,
        m3u8Tracks: _m3u8Tracks,
        episodeRequest: _episodeRequest,
        position: _position,
        pendingResumePosition: _pendingResumePosition,
        isMounted: mounted,
        initPlayer: (url, {inheritPosition}) => _initPlayer(url, inheritPosition: inheritPosition),
        showOsd: (text, icon) => _showOsd(text: text, icon: icon),
        isCurrentEpisode: _isCurrentEpisode,
      );

  Future<bool> _tryFailoverToBackup() => PlayerTrackController.tryFailoverToBackup(
        episodeRequest: _episodeRequest,
        currentTrack: _currentTrack,
        m3u8Tracks: _m3u8Tracks,
        failedTrackUrls: _failedTrackUrls,
        episodes: widget.episodes,
        currentEpIndex: _currentEpIndex,
        currentBackupIndex: _currentBackupIndex,
        resolvedPlayUrl: _resolvedPlayUrl,
        position: _position,
        pendingResumePosition: _pendingResumePosition,
        isCurrentEpisode: _isCurrentEpisode,
        openAlternateTrack: _openAlternateTrack,
        initPlayer: (url, {inheritPosition}) => _initPlayer(url, inheritPosition: inheritPosition),
        onBackupIndexChanged: (idx) => _currentBackupIndex = idx,
        showOsd: (text, icon) => _showOsd(text: text, icon: icon),
      );

  void _toggleMute() {
    if (_isMuted || _volume <= 0) {
      final restored = _volumeBeforeMute > 0 ? _volumeBeforeMute : 80.0;
      setState(() {
        _isMuted = false;
        _volume = restored;
      });
      _player.setVolume(restored);
      _showOsd(text: '取消静音 (${restored.toInt()}%)', icon: Icons.volume_up);
    } else {
      _volumeBeforeMute = _volume;
      setState(() {
        _isMuted = true;
        _volume = 0.0;
      });
      _player.setVolume(0.0);
      _showOsd(text: '已静音', icon: Icons.volume_off);
    }
    _startHideTimer();
  }

  String _formatPlaybackError(String rawErr, String? playUrl) =>
      PlayerTrackController.formatPlaybackError(rawErr, playUrl);

  void _retryCurrentEpisode() async {
    _hasRetriedLazyResolve = false;
    _currentBackupIndex = 0;
    _failedTrackUrls.clear();
    setState(() {
      _playbackError = null;
      _isBuffering = true;
    });

    // 优先尝试重新求值 @lazyRule 获取全新可用直链 (避免重试原已失效的过期链接)
    final healed = await _trySelfHealWithFreshLazyUrl();
    if (healed) return;

    final target = (widget.episodes != null && _currentEpIndex < widget.episodes!.length)
        ? (widget.episodes![_currentEpIndex]['url'] ?? widget.videoUrl)
        : widget.videoUrl;
    final currentPos = _position > Duration.zero ? _position : _pendingResumePosition;
    _initPlayer(target, inheritPosition: currentPos);
  }

  void _switchEpisode(int index) {
    _currentBackupIndex = 0;
    _hasRetriedLazyResolve = false;
    if (widget.episodes == null || index < 0 || index >= widget.episodes!.length) return;
    final ep = widget.episodes![index];
    final newUrl = ep['url'] ?? '';
    if (newUrl.isEmpty) return;

    setState(() {
      _currentEpIndex = index;
      _showEpisodeDrawer = false;
      _dismissAutoNext = false;
      _playbackError = null;
      _position = Duration.zero;
      _duration = Duration.zero;
      _bufferPosition = Duration.zero;
      _danmakuList = [];
      _pendingResumePosition = null;
      _isResumePending = false;
      _hasAppliedResume = false;
    });

    _showOsd(text: '正在切换: ${ep['title'] ?? '第${index + 1}集'}');
    _initPlayer(newUrl);
    _loadDanmaku();
  }

  String _cleanEpTitle(Map<String, String> ep, int index) {
    final raw = (ep['title'] ?? '').trim();
    final clean = raw.isNotEmpty ? HikerRichText.getPlainText(raw).trim() : '';
    return clean.isNotEmpty ? clean : '第${index + 1}集';
  }

  int _rangeIndexForEpisode(int epIndex, int totalCount, bool reversed) {
    if (totalCount <= _episodePageSize) return 0;
    final displayPos = reversed ? (totalCount - 1 - epIndex) : epIndex;
    return (displayPos ~/ _episodePageSize).clamp(0, (totalCount - 1) ~/ _episodePageSize);
  }

  void _openEpisodeDrawer() {
    final total = widget.episodes?.length ?? 0;
    setState(() {
      _showEpisodeDrawer = true;
      _isBatchDownloadMode = false;
      _episodeRangeIndex = _rangeIndexForEpisode(_currentEpIndex, total, _isEpisodesReversed);
    });
    _hideControlsTimer?.cancel();
    _loadExistingDownloadTasks();
  }

  /// 异步读取本地所有已登记的下载任务，构建当前剧集状态映射
  Future<void> _loadExistingDownloadTasks() async {
    final map = await PlayerDownloadManager.loadExistingDownloadTasks(widget.title);
    if (mounted) setState(() => _downloadStatusMap = map);
  }

  /// 激活播放列表批量下载模式 (对齐 Electron PlaylistHeaderToolbar -> BatchDownloadDialog)
  void _enterBatchDownloadMode() {
    final total = widget.episodes?.length ?? 0;
    if (total == 0) return;

    setState(() {
      _showEpisodeDrawer = true;
      _isBatchDownloadMode = true;
      _episodeRangeIndex = _rangeIndexForEpisode(_currentEpIndex, total, _isEpisodesReversed);
      // 默认选中当前正在播放项（参考 Electron BatchDownloadDialog 初始选中）
      _selectedDownloadIndices.clear();
      _selectedDownloadIndices.add(_currentEpIndex);
    });
    _hideControlsTimer?.cancel();
    _loadExistingDownloadTasks();
  }

  /// 全选 / 取消全选切换 (对齐 Electron toggleSelectAll)
  void _toggleSelectAllDownloads() {
    final total = widget.episodes?.length ?? 0;
    if (total == 0) return;
    setState(() {
      if (_selectedDownloadIndices.length == total) {
        _selectedDownloadIndices.clear();
      } else {
        _selectedDownloadIndices.clear();
        for (int i = 0; i < total; i++) {
          _selectedDownloadIndices.add(i);
        }
      }
    });
  }

  /// 单项选择切换
  void _toggleDownloadItem(int index) {
    setState(() {
      if (_selectedDownloadIndices.contains(index)) {
        _selectedDownloadIndices.remove(index);
      } else {
        _selectedDownloadIndices.add(index);
      }
    });
  }

  /// 触发离线下载逻辑（统一入口：多集呼出播放列表批量模式，单集直接入队）
  void _handleDownloadAction(BuildContext context) {
    if (widget.episodes != null && widget.episodes!.length > 1) {
      _enterBatchDownloadMode();
    } else {
      _downloadEpisodeAtIndex(_currentEpIndex);
    }
  }

  /// 缓存指定集
  Future<bool> _downloadEpisodeAtIndex(int epIndex, {bool showToast = true}) =>
      PlayerDownloadManager.downloadEpisodeAtIndex(
        epIndex: epIndex,
        seriesTitle: widget.title,
        ruleTitle: widget.ruleTitle,
        episodes: widget.episodes,
        defaultVideoUrl: widget.videoUrl,
        resolvedPlayUrl: _resolvedPlayUrl ?? _currentTrack?.url,
        currentEpIndex: _currentEpIndex,
        showOsd: (text, icon) => _showOsd(text: text, icon: icon),
        showToast: showToast,
      );

  /// 批量开始下载选中的剧集 (对齐 Electron handleConfirmDownload)
  Future<void> _startBatchDownload() async {
    if (_selectedDownloadIndices.isEmpty) return;
    setState(() => _isEnqueueingBatch = true);

    final successCount = await PlayerDownloadManager.startBatchDownload(
      selectedIndices: _selectedDownloadIndices,
      seriesTitle: widget.title,
      ruleTitle: widget.ruleTitle,
      episodes: widget.episodes,
      defaultVideoUrl: widget.videoUrl,
      resolvedPlayUrl: _resolvedPlayUrl ?? _currentTrack?.url,
      currentEpIndex: _currentEpIndex,
      showOsd: (text, icon) => _showOsd(text: text, icon: icon),
    );

    if (mounted) {
      setState(() {
        _isEnqueueingBatch = false;
        _isBatchDownloadMode = false;
      });
      _showOsd(
        text: '已添加 $successCount 个视频至后台下载队列',
        icon: Icons.download_done_rounded,
      );
      _loadExistingDownloadTasks();
    }
  }

  String _formatDuration(Duration d) => PlayerDownloadManager.formatDuration(d);

  Future<void> _setFullscreen(bool fullscreen, {bool showOsd = true}) async {
    if (_isFullscreen == fullscreen) return;
    if (mounted) {
      setState(() => _isFullscreen = fullscreen);
    } else {
      _isFullscreen = fullscreen;
    }
    DeviceProfile.playerFullscreenNotifier.value = fullscreen;

    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      await SystemChrome.setEnabledSystemUIMode(
        fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
      if (fullscreen) {
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      } else {
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
          DeviceOrientation.portraitUp,
        ]);
      }
    } else if (!kIsWeb && Platform.isWindows) {
      try {
        await _windowChannel.invokeMethod('setFullscreen', {'fullscreen': fullscreen});
      } catch (_) {}
    }

    if (showOsd && mounted) {
      _showOsd(
        text: fullscreen ? '已进入全屏 (Esc/F 退出)' : '已退出全屏',
        icon: fullscreen ? Icons.fullscreen : Icons.fullscreen_exit,
      );
      _startHideTimer();
    }
  }

  Future<void> _enterInAppMiniWindow() async {
    if (_isFullscreen) {
      await _setFullscreen(false, showOsd: false);
    }
    _handedOffToPip = true;
    VideoPipManager.instance.enterInAppPip(
      VideoPipSession(
        player: _player,
        controller: _controller,
        videoUrl: widget.videoUrl,
        title: widget.title,
        ruleTitle: widget.ruleTitle,
        detailUrl: widget.detailUrl,
        episodes: widget.episodes,
        currentEpIndex: _currentEpIndex,
        m3u8Tracks: _m3u8Tracks,
        currentTrack: _currentTrack,
        currentHeaders: _currentHeaders,
        playbackRate: _playbackRate,
        danmakuList: _danmakuList,
        danmakuEnabled: _danmakuEnabled,
        resolvedPlayUrl: _resolvedPlayUrl,
      ),
    );
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _episodeRequest?.complete();
    VideoPipManager.instance.isInSystemPip.removeListener(_onSystemPipChanged);
    VideoPipManager.instance.setAutoPipOnLeave(false);
    DeviceProfile.playerFullscreenNotifier.value = false;
    if (_isFullscreen) {
      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      } else if (!kIsWeb && Platform.isWindows) {
        _windowChannel.invokeMethod('setFullscreen', {'fullscreen': false}).catchError((_) {});
      }
    }
    _hideControlsTimer?.cancel();
    _osdTimer?.cancel();
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _subscriptions.clear();
    _keyboardFocusNode.dispose();

    if (!kIsWeb && Platform.isAndroid) {
      _windowChannel.invokeMethod('resetBrightness').catchError((_) {});
    }

    // 脱机静默记录足迹 (规范 6.3: 处于断点恢复就绪对齐期间严禁记录，避免用户未完全加载即退出将历史覆写成 0 秒)
    final canSave = !_isResumePending &&
        _position.inSeconds > 5 &&
        (_pendingResumePosition == null || _position.inSeconds >= (_pendingResumePosition!.inSeconds - 5)) &&
        widget.detailUrl != null;
    if (canSave) {
      final epTitle = widget.episodes != null && _currentEpIndex < widget.episodes!.length
          ? widget.episodes![_currentEpIndex]['title'] ?? widget.title
          : widget.title;

      AppDatabase.instance.recordHistory(
        ruleTitle: widget.ruleTitle ?? '未知规则',
        seriesTitle: widget.title,
        episodeTitle: epTitle,
        detailUrl: widget.detailUrl!,
        videoUrl: _currentTrack?.url ?? widget.videoUrl,
        progress: _position.inSeconds,
        duration: _duration.inSeconds,
      );

      // 云端协同：仅上报微量高价值播放接力指针（~300字节），大历史与大文件留在本地与私有WebDAV
      CloudHandoffService.instance.reportPlaybackPointer(
        seriesTitle: widget.title,
        episodeTitle: epTitle,
        ruleTitle: widget.ruleTitle ?? '未知规则',
        positionSeconds: _position.inSeconds,
        durationSeconds: _duration.inSeconds,
        videoUrl: _currentTrack?.url ?? widget.videoUrl,
        detailUrl: widget.detailUrl,
      );
    }

    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    if (!_handedOffToPip) {
      _player.dispose();
    }
    super.dispose();
  }

  /// 加载阶段视口（禁用默认红条控件，完全由自定义控栏接管: controls: NoVideoControls）
  Widget _buildLoadingStage() {
    final epTitle = widget.episodes != null &&
            _currentEpIndex >= 0 &&
            _currentEpIndex < widget.episodes!.length
        ? widget.episodes![_currentEpIndex]['title'] ?? widget.title
        : widget.title;
    return PlayerStateViews.buildLoadingStage(
      context: context,
      title: epTitle,
      isResolvingSource: _resolvingSource,
    );
  }

  /// 电视遥控器与物理返回键三层分级收拢防护 (抽屉 -> 控制栏 -> 退出全屏 -> 退出页面)
  bool _handleBackAction() {
    if (_showEpisodeDrawer) {
      setState(() {
        _showEpisodeDrawer = false;
        _isBatchDownloadMode = false;
      });
      _startHideTimer();
      return false;
    }
    if (_showControls) {
      setState(() => _showControls = false);
      _hideControlsTimer?.cancel();
      return false;
    }
    if (_isFullscreen) {
      _setFullscreen(false);
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final screenWidth = media.size.width;
    final screenHeight = media.size.height;
    final isTv = DeviceProfile.isTv(context);
    final isSmallScreen = screenWidth < 600;

    return PopScope(
      canPop: !_showEpisodeDrawer && !_showControls && !_isFullscreen,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        final canExit = _handleBackAction();
        if (canExit && mounted) {
          Navigator.maybePop(context);
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: KeyboardListener(
          focusNode: _keyboardFocusNode,
          autofocus: true,
          onKeyEvent: (KeyEvent event) {
            PlayerKeyboardController.handleKeyEvent(
              event: event,
              showControls: _showControls,
              isPlaying: _isPlaying,
              position: _position,
              duration: _duration,
              currentVolume: _volume,
              danmakuEnabled: _danmakuEnabled,
              isFullscreen: _isFullscreen,
              currentEpIndex: _currentEpIndex,
              totalEpisodes: widget.episodes?.length ?? 0,
              onWakeControls: () => setState(() => _showControls = true),
              onPlayOrPause: _player.playOrPause,
              onPlay: _player.play,
              onPause: _player.pause,
              onOpenEpisodeDrawer: _openEpisodeDrawer,
              onSeek: (target) {
                _isResumePending = false;
                _hasAppliedResume = true;
                _player.seek(target);
              },
              onSwitchEpisode: _switchEpisode,
              onVolumeChanged: (newVol) {
                setState(() => _volume = newVol);
                _player.setVolume(newVol);
              },
              onToggleMute: _toggleMute,
              onToggleDanmaku: () {
                setState(() => _danmakuEnabled = !_danmakuEnabled);
                _showOsd(
                  text: _danmakuEnabled ? '弹幕已开启' : '弹幕已关闭',
                  icon: _danmakuEnabled ? Icons.comment : Icons.comments_disabled,
                );
              },
              onToggleFullscreen: _setFullscreen,
              onBackAction: _handleBackAction,
              onTriggerBack: () => Navigator.maybePop(context),
              showOsd: (text, icon) => _showOsd(text: text, icon: icon),
              startHideTimer: _startHideTimer,
              cancelHideTimer: () => _hideControlsTimer?.cancel(),
            );
          },
        child: PlayerGestureDetector(
          isLocked: _isLocked,
          screenWidth: screenWidth,
          screenHeight: screenHeight,
          position: _position,
          duration: _duration,
          currentBrightness: _brightness,
          currentVolume: _volume,
          currentPlaybackRate: _playbackRate,
          onTap: _toggleControls,
          onHoverWake: () {
            if (_showEpisodeDrawer) return;
            if (!_showControls) {
              setState(() => _showControls = true);
            }
            _startHideTimer();
          },
          onBrightnessChanged: (newBrightness) {
            setState(() => _brightness = newBrightness);
            if (!kIsWeb && Platform.isAndroid) {
              _windowChannel.invokeMethod('setBrightness', {'brightness': newBrightness}).catchError((_) {});
            }
            _showOsd(
              text: '亮度 ${(newBrightness * 100).toInt()}%',
              icon: Icons.brightness_6,
            );
          },
          onVolumeChanged: (newVol) {
            _volume = newVol;
            _player.setVolume(newVol);
            _showOsd(
              text: '音量 ${newVol.toInt()}%',
              icon: newVol == 0 ? Icons.volume_off : Icons.volume_up,
            );
          },
          onSeekTargetChanged: (target) {
            final secondsDelta = (target - _position).inSeconds;
            final sign = secondsDelta >= 0 ? '+' : '';
            _showOsd(
              text: '[$sign$secondsDelta秒] ${_formatDuration(target)} / ${_formatDuration(_duration)}',
              icon: secondsDelta >= 0 ? Icons.fast_forward : Icons.fast_rewind,
            );
          },
          onSeekCommitted: (target) {
            _isResumePending = false;
            _hasAppliedResume = true;
            _player.seek(target);
            _startHideTimer();
          },
          onSeekBackward10s: () {
            _isResumePending = false;
            _hasAppliedResume = true;
            final target = _position - const Duration(seconds: 10);
            _player.seek(target < Duration.zero ? Duration.zero : target);
            _showOsd(text: '快退 10 秒', icon: Icons.replay_10);
            _startHideTimer();
          },
          onSeekForward10s: () {
            _isResumePending = false;
            _hasAppliedResume = true;
            final target = _position + const Duration(seconds: 10);
            _player.seek(target > _duration ? _duration : target);
            _showOsd(text: '快进 10 秒', icon: Icons.forward_10);
            _startHideTimer();
          },
          onTogglePlayPause: () {
            _player.playOrPause();
            _showOsd(
              text: _isPlaying ? '暂停' : '播放',
              icon: _isPlaying ? Icons.pause : Icons.play_arrow,
            );
            _startHideTimer();
          },
          onLongPressFastForward: (active) {
            if (active) {
              _player.setRate(2.0);
              _showOsd(text: '2.0X 倍速播放中', icon: Icons.speed);
            } else {
              _player.setRate(_playbackRate);
              _showOsd(text: '恢复播放 (${_playbackRate}X)', icon: Icons.play_arrow);
              _startHideTimer();
            }
          },
          child: PlayerViewportOverlay(
            isInitialized: _isInitialized,
            controller: _controller,
            fitMode: _fitMode,
            loadingStage: _buildLoadingStage(),
            danmakuList: _danmakuList,
            position: _position,
            danmakuEnabled: _danmakuEnabled,
            danmakuOpacity: _danmakuOpacity,
            danmakuFontSize: _danmakuFontSize,
            brightness: _brightness,
            isBuffering: _isBuffering,
            playbackError: _playbackError,
            onRetryPlayback: _retryCurrentEpisode,
            hasAlternativeTracks: _m3u8Tracks.length > 1,
            onSwitchAlternativeTrack: () {
              final currentIdx =
                  _currentTrack != null ? _m3u8Tracks.indexOf(_currentTrack!) : -1;
              final nextIdx = (currentIdx + 1) % _m3u8Tracks.length;
              if (_episodeRequest != null) {
                _openAlternateTrack(_m3u8Tracks[nextIdx], _episodeRequest!);
              }
            },
            hasEpisodes: widget.episodes != null && widget.episodes!.length > 1,
            onOpenEpisodeDrawer: () => setState(() => _showEpisodeDrawer = true),
            hasNextEpisode: widget.episodes != null &&
                _currentEpIndex + 1 < widget.episodes!.length,
            onNextEpisode: () => _switchEpisode(_currentEpIndex + 1),
            onBack: () => Navigator.maybePop(context),
            osdPrompt: _osdPrompt,
            osdIcon: _osdIcon,
            isTv: isTv,
            showControls: _showControls,
            inSystemPip: _inSystemPip,
            isLocked: _isLocked,
            screenHeight: screenHeight,
            onToggleLock: () {
              setState(() => _isLocked = !_isLocked);
              _showOsd(
                text: _isLocked ? '屏幕已锁定' : '屏幕已解锁',
                icon: _isLocked ? Icons.lock : Icons.lock_open,
              );
              _startHideTimer();
            },
            title: widget.title,
            subtitle: widget.episodes != null && _currentEpIndex < widget.episodes!.length
                ? _cleanEpTitle(widget.episodes![_currentEpIndex], _currentEpIndex)
                : null,
            resolvedPlayUrl: _resolvedPlayUrl ?? _currentTrack?.url ?? widget.videoUrl,
            isSmallScreen: isSmallScreen,
            systemPipSupported: _systemPipSupported,
            m3u8Tracks: _m3u8Tracks,
            currentTrack: _currentTrack,
            playbackRate: _playbackRate,
            onToggleDanmaku: () {
              setState(() => _danmakuEnabled = !_danmakuEnabled);
              _showOsd(
                text: _danmakuEnabled ? '弹幕已开启' : '弹幕已关闭',
                icon: _danmakuEnabled ? Icons.comment : Icons.comments_disabled,
              );
            },
            onOpenDanmakuSettings: _showDanmakuSettingsSheet,
            onOpenMoreSettings: () => _showPlayerMoreSettingsSheet(context),
            onSelectTrack: _switchTrack,
            onSelectFitMode: (fit) => setState(() => _fitMode = fit),
            onSelectPlaybackRate: (rate) {
              setState(() => _playbackRate = rate);
              _player.setRate(rate);
              _showOsd(text: '${rate}x 倍速', icon: Icons.speed);
            },
            onEnterInAppPip: _enterInAppMiniWindow,
            onEnterSystemPip: () => VideoPipManager.instance.enterSystemPip(),
            onPausePlayer: () => _player.pause(),
            duration: _duration,
            bufferPosition: _bufferPosition,
            isPlaying: _isPlaying,
            isFullscreen: _isFullscreen,
            screenWidth: screenWidth,
            episodes: widget.episodes,
            currentEpIndex: _currentEpIndex,
            onTogglePlayPause: () {
              _player.playOrPause();
              _startHideTimer();
            },
            onSeek: (value) {
              _isResumePending = false;
              _hasAppliedResume = true;
              _player.seek(value);
              _startHideTimer();
            },
            onSeekForward: () {
              _isResumePending = false;
              _hasAppliedResume = true;
              _player.seek(_position + const Duration(seconds: 10));
              _startHideTimer();
            },
            onSeekBackward: () {
              _isResumePending = false;
              _hasAppliedResume = true;
              _player.seek(_position - const Duration(seconds: 10));
              _startHideTimer();
            },
            onPreviousEpisode: _currentEpIndex > 0
                ? () => _switchEpisode(_currentEpIndex - 1)
                : null,
            onToggleFullscreen: () => _setFullscreen(!_isFullscreen),
            onInteractionStart: () => _hideControlsTimer?.cancel(),
            onInteractionEnd: _startHideTimer,
            episodeDrawer: (_showEpisodeDrawer && widget.episodes != null)
                ? _buildEpisodeDrawer(screenWidth)
                : null,
            autoNextOverlay: (_isInitialized &&
                    !_isLocked &&
                    !_dismissAutoNext &&
                    _duration.inSeconds > 30 &&
                    (_duration - _position).inSeconds <= 15 &&
                    (_duration - _position).inSeconds > 0 &&
                    widget.episodes != null &&
                    _currentEpIndex < widget.episodes!.length - 1)
                ? _buildAutoNextEpisodeOverlay()
                : null,
          ),
        ),
      ),
    ),
  );
  }

  Widget _buildEpisodeDrawer(double screenWidth) {
    return PlayerEpisodeDrawer(
      screenWidth: screenWidth,
      episodes: widget.episodes!,
      currentEpIndex: _currentEpIndex,
      episodePageSize: _episodePageSize,
      episodeRangeIndex: _episodeRangeIndex,
      isEpisodesReversed: _isEpisodesReversed,
      isBatchDownloadMode: _isBatchDownloadMode,
      selectedDownloadIndices: _selectedDownloadIndices,
      downloadStatusMap: _downloadStatusMap,
      isEnqueueingBatch: _isEnqueueingBatch,
      onSelectEpisode: _switchEpisode,
      onRangeIndexChanged: (idx) => setState(() => _episodeRangeIndex = idx),
      onToggleReversed: () {
        setState(() {
          _isEpisodesReversed = !_isEpisodesReversed;
          _episodeRangeIndex = PlayerEpisodeDrawer.rangeIndexForEpisode(
              _currentEpIndex, widget.episodes!.length, _isEpisodesReversed, _episodePageSize);
        });
      },
      onEnterBatchDownloadMode: _enterBatchDownloadMode,
      onExitBatchDownloadMode: () => setState(() => _isBatchDownloadMode = false),
      onToggleSelectAll: _toggleSelectAllDownloads,
      onToggleDownloadItem: _toggleDownloadItem,
      onStartBatchDownload: _startBatchDownload,
      onClose: () => setState(() {
        _showEpisodeDrawer = false;
        _isBatchDownloadMode = false;
      }),
    );
  }

  Widget _buildAutoNextEpisodeOverlay() {
    final nextIdx = _currentEpIndex + 1;
    final nextEp = widget.episodes![nextIdx];
    final nextTitle = _cleanEpTitle(nextEp, nextIdx);
    final remainingSecs = (_duration - _position).inSeconds;

    if (remainingSecs <= 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_dismissAutoNext) {
          _switchEpisode(nextIdx);
        }
      });
    }

    return PlayerStateViews.buildAutoNextEpisodeOverlay(
      context: context,
      nextTitle: nextTitle,
      remainingSecs: remainingSecs,
      showControls: _showControls,
      onPlayNext: () => _switchEpisode(nextIdx),
      onDismiss: () => setState(() => _dismissAutoNext = true),
    );
  }
}
