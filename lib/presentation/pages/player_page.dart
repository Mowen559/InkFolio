import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;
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
import '../../core/player/multi_line_racing_engine.dart';
import '../../core/player/danmaku_service.dart';
import '../../core/player/danmaku_plugin_provider.dart';
import '../../core/sync/cloud_handoff_service.dart';
import '../../core/player/dlna_service.dart';
import '../../core/player/video_pip_manager.dart';
import '../../core/player/magnet/magnet_manager.dart';
import '../../core/player/thunder_service.dart';
import '../components/tv_focusable_card.dart';
import '../components/danmaku_view.dart';
import '../components/danmaku_heatmap.dart';
import '../components/cast_control_sheet.dart';
import '../components/magnet_episode_sheet.dart';
import '../components/hiker_rich_text.dart';
import '../../core/player/hiker_media_action.dart';
import '../../core/router/hiker_action_parser.dart';
import '../../core/download/download_service.dart';
import 'downloads_page.dart';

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
  bool _hasRenderedFirstFrame = false;

  // 断点续播与进度同步守护锁 (规范 6.3: 规避未加载就绪提前跳转与 0 秒历史冲刷覆写)
  Duration? _pendingResumePosition;
  Duration? _initialResumeTarget;
  bool _isResumePending = false;
  bool _hasAppliedResume = false;
  bool _isSeekingResume = false;
  bool _isUserSeeking = false;
  DateTime? _firstShortDurationAt;
  DateTime? _resumePendingStartedAt;
  DateTime? _resumeSeekSentAt;
  int _resumeRetryCount = 0;

  void _clearResumeGuard({bool userInitiated = false}) {
    _isResumePending = false;
    _hasAppliedResume = true;
    _isSeekingResume = false;
    _pendingResumePosition = null;
    _resumeRetryCount = 0;
    _resumeSeekSentAt = null;
    if (userInitiated) {
      _initialResumeTarget = null;
    }
    _firstShortDurationAt = null;
    _resumePendingStartedAt = null;
    _checkFirstFrameRendered();
  }

  void _userSeek(Duration target) {
    _clearResumeGuard(userInitiated: true);
    _isUserSeeking = true;
    _player.seek(target);
    Future.delayed(const Duration(milliseconds: 1200), () {
      if (mounted) _isUserSeeking = false;
    });
  }

  void _checkFirstFrameRendered([Duration? currentEnginePos]) {
    if (_hasRenderedFirstFrame || !mounted) return;
    if (_playbackError != null) {
      setState(() => _hasRenderedFirstFrame = true);
      return;
    }

    final pos = currentEnginePos ?? _position;
    final w = _player.state.width ?? 0;

    // 画面完整加载判定：视频流宽高已解析 (>0) 且 脱离初次缓冲 (!_isBuffering) 且 时长已知 (>0)
    // 或已有实际流媒体位置前进 (pos.inSeconds > 0)
    if ((w > 0 && !_isBuffering && _duration > Duration.zero) ||
        pos.inSeconds > 0 ||
        (_isPlaying && _duration > Duration.zero && !_isBuffering && w > 0)) {
      setState(() => _hasRenderedFirstFrame = true);
      _checkAndApplyResumeIfReady(pos);
    }
  }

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

  // 滑动手势状态
  String _dragMode = 'none'; // 'left' | 'right' | 'horizontal'
  double _dragStartY = 0;
  double _dragStartX = 0;
  Duration _seekTarget = Duration.zero;
  bool _isLongPressing2x = false;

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
  bool _focusOnControls = false;
  final FocusNode _progressBarFocusNode = FocusNode();
  final FocusNode _playPauseFocusNode = FocusNode();
  final FocusNode _episodesFocusNode = FocusNode();
  final FocusNode _speedFocusNode = FocusNode();
  final FocusNode _qualityFocusNode = FocusNode();
  final FocusNode _fitFocusNode = FocusNode();
  final FocusNode _danmakuFocusNode = FocusNode();
  final FocusNode _moreSettingsFocusNode = FocusNode();
  final FocusNode _prevEpFocusNode = FocusNode();
  final FocusNode _nextEpFocusNode = FocusNode();
  final FocusNode _rewindFocusNode = FocusNode();
  final FocusNode _fastForwardFocusNode = FocusNode();
  final FocusNode _topBackFocusNode = FocusNode(debugLabel: 'topBack');
  final FocusNode _topPipFocusNode = FocusNode(debugLabel: 'topPip');
  final FocusNode _topCastFocusNode = FocusNode(debugLabel: 'topCast');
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

  /// 校验流媒体是否已完整加载出画就绪，并在解码管线稳态后显式执行精准跳转
  void _checkAndApplyResumeIfReady([Duration? currentEnginePos]) {
    if (!_isResumePending || _hasAppliedResume) return;
    final target = _pendingResumePosition;
    if (target == null || target.inSeconds <= 3) {
      _clearResumeGuard();
      return;
    }

    // 铁律：画面未完全加载出画、仍在初次缓冲或时长未决前，绝对禁止提前向底层发送 seek，也绝不跳动进度指针
    if (!_hasRenderedFirstFrame || _duration <= Duration.zero || _isBuffering) {
      return;
    }

    // 1. HLS 首切片早产时长自愈机制：若上报总时长小于目标断点，阶梯式主动探测并防死锁
    if (_duration.inSeconds <= target.inSeconds) {
      _firstShortDurationAt ??= DateTime.now();
      final elapsed = DateTime.now().difference(_firstShortDurationAt!);
      if (elapsed >= const Duration(seconds: 4)) {
        if (!_isSeekingResume) {
          _isSeekingResume = true;
          _player.seek(target).catchError((_) {});
          Future.delayed(const Duration(milliseconds: 1500), () {
            if (mounted && _isResumePending) _isSeekingResume = false;
          });
        }
      }
      if (elapsed >= const Duration(seconds: 8)) {
        _clearResumeGuard();
      }
      return;
    }
    _firstShortDurationAt = null;

    // 2. 超时自愈保险 (最多等待 10 秒)
    _resumePendingStartedAt ??= DateTime.now();
    if (DateTime.now().difference(_resumePendingStartedAt!) >= const Duration(seconds: 10)) {
      debugPrint('[PlayerPage] 断点恢复超时 10s，平稳解除守护锁 (目标: $target)');
      _clearResumeGuard();
      return;
    }

    // 3. 核心机制：首帧出画后，等待 SurfaceView 与 MediaCodec 脱离 FLUSHING 稳态 (400ms)，
    // 显式驱动一次精准 seek，彻底驱动真实画面从片头真正切换到断点！(等同于用户手动调整进度)
    if (_isSeekingResume) return;
    _isSeekingResume = true;
    _resumeSeekSentAt = DateTime.now();
    debugPrint('[PlayerPage] 画面出画就绪，稳态延迟 400ms 显式下发 seek 驱动真实画面: $target (重试: $_resumeRetryCount)');
    Future.delayed(const Duration(milliseconds: 400), () {
      if (!mounted || !_isResumePending || _hasAppliedResume) return;
      _player.seek(target).then((_) {
        debugPrint('[PlayerPage] seek 真实指令已成功送达底层 mpv: $target');
        Future.delayed(const Duration(milliseconds: 1200), () {
          if (mounted && _isResumePending && !_hasAppliedResume) {
            _isSeekingResume = false;
          }
        });
      }).catchError((e) {
        debugPrint('[PlayerPage] 就绪态断点跳转异常: $e');
        if (mounted) {
          _isSeekingResume = false;
        }
      });
    });
  }

  void _attachPlayerListeners() {
    if (_listenersAttached) return;
    _listenersAttached = true;
    int lastSavedSec = 0;
    _subscriptions.add(
      _player.stream.position.listen((pos) {
        if (mounted) {
          _checkFirstFrameRendered(pos);

          // 断点恢复防冲刷铁律：若处于恢复中且目标断点在 3 秒后
          if (_isResumePending && _pendingResumePosition != null) {
            final target = _pendingResumePosition!;
            final targetSec = target.inSeconds;

            // 情况 A：底层时间戳真实到达目标断点附近 (>= targetSec - 3)
            // 铁律：必须是在显式发出 seek 指令后收到的真实帧，彻底避免被起播静态伪属性欺骗
            if (_resumeSeekSentAt != null && pos.inSeconds >= targetSec - 3) {
              _initialResumeTarget = null;
              _clearResumeGuard();
              setState(() => _position = pos);
              _showOsd(
                text: '已自动恢复到上次播放位置 ${_formatDuration(target)}',
                icon: Icons.history_rounded,
              );
              return;
            }

            // 情况 B：底层时间戳仍在片头 (< targetSec - 3) -> 严密拦截并自愈重试
            // 1. 绝对坚决拦截底层片头帧！禁止更新 _position 冲刷 UI，禁止写入数据库
            // 2. 检测底层画面是否仍滞留在片头，若已发出 seek 超过 1200ms 底层依然在片头，执行补偿重试
            if (_resumeSeekSentAt != null &&
                DateTime.now().difference(_resumeSeekSentAt!) >= const Duration(milliseconds: 1200) &&
                !_isSeekingResume &&
                _resumeRetryCount < 3) {
              _resumeRetryCount++;
              debugPrint('[PlayerPage] 底层画面仍滞留片头 (当前: $pos, 目标: $target)，执行第 $_resumeRetryCount 次补偿 seek');
              _checkAndApplyResumeIfReady(pos);
            }
            return;
          } else if (_initialResumeTarget != null && pos.inSeconds >= _initialResumeTarget!.inSeconds - 3) {
            _initialResumeTarget = null;
          }

          // 防回弹倒流绝对铁律：若非用户主动拖拽，且当前 UI 进度已有实质推进 (>5s)，
          // 凡是比当前进度倒退 5 秒以上的时间戳一律坚决丢弃，彻底杜绝解码管线重置将 05:09 覆写回 00:04！
          if (!_isUserSeeking && _position.inSeconds > 5 && pos.inSeconds < (_position.inSeconds - 5)) {
            debugPrint('[PlayerPage] 过滤底层解码管线异常回弹倒流时间戳: $pos (保留当前进度: $_position)');
            return;
          }

          setState(() => _position = pos);
          _checkAndApplyResumeIfReady(pos);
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
          _checkFirstFrameRendered();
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
        if (mounted) {
          setState(() => _isBuffering = buffering);
          _checkFirstFrameRendered();
          if (!buffering) _checkAndApplyResumeIfReady();
        }
      }),
    );

    _subscriptions.add(
      _player.stream.width.listen((width) {
        if (mounted && width != null && width > 0) {
          _checkFirstFrameRendered();
          _checkAndApplyResumeIfReady();
        }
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
              _hasRenderedFirstFrame = true;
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
          _checkFirstFrameRendered();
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
        debugPrint('[PlayerPage] 线路解析异常: ' + error.runtimeType.toString());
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

    // 磁力链接与流媒体引擎拦截与边下边播分流
    final trimmedTarget = targetUrl.trim();
    if (MagnetStreamingManager.isMagnetOrThunder(trimmedTarget)) {
      final supportedDrivers = MagnetStreamingManager.instance.getSupportedDrivers();
      if (supportedDrivers.isEmpty) {
        setState(() {
          _resolvingSource = false;
          _isBuffering = false;
          _playbackError = '当前运行环境暂无可用的磁力流媒体解析引擎。';
        });
        return;
      }

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_isCurrentEpisode(request)) return;
        MagnetEpisodeSheet.show(
          context,
          magnetUrl: trimmedTarget,
          title: widget.title,
          onStreamReady: (streamRes) {
            if (!mounted) return;
            _initPlayer(streamRes.streamUrl, inheritPosition: inheritPosition);
          },
        );
      });
      return;
    }

    final entries = hikerVideoChoices(targetUrl.trim());

    // 存在多线路时优先启动高并发异步赛马
    if (entries.length > 1) {
      final winner = await MultiLineRacingEngine.instance.raceMultiLinePlayback(
        rawPlayUrl: targetUrl.trim(),
        ruleTitle: widget.ruleTitle,
        detailUrl: widget.detailUrl,
      );
      if (!_isCurrentEpisode(request)) return;
      if (winner.isMultiLine && winner.playUrl.isNotEmpty) {
        final winnerTrack = M3u8Track(
          label: winner.lineName,
          url: winner.playUrl,
          bandwidth: 0,
          isDefault: true,
          headers: winner.headers,
        );
        _currentTrack = winnerTrack;
        _currentHeaders = winner.headers;
        _m3u8Tracks = [winnerTrack, ...winner.candidateTracks.where((t) => t.url != winnerTrack.url)];
      }
    }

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
        if ((savedProgress == null || savedProgress <= 3) && openTarget != targetUrl) {
          savedProgress = await AppDatabase.instance.getPlaybackProgress(
            openTarget,
            detailUrl: widget.detailUrl,
            episodeTitle: currentEpTitle,
          );
        }
      }
    } catch (e) {
      debugPrint('[PlayerPage] 查询历史播放进度异常: $e');
    }

    if (!_isCurrentEpisode(request)) return;
    _firstShortDurationAt = null;
    _resumePendingStartedAt = null;
    _isSeekingResume = false;
    if (savedProgress != null && savedProgress > 3) {
      _pendingResumePosition = Duration(seconds: savedProgress);
      _initialResumeTarget = _pendingResumePosition;
      _isResumePending = true;
      _hasAppliedResume = false;
    } else {
      _pendingResumePosition = null;
      _initialResumeTarget = null;
      _isResumePending = false;
      _hasAppliedResume = false;
      _firstShortDurationAt = null;
    }

    await configurePlayerDirectAndUa(
      _player,
      userAgent: _currentHeaders['User-Agent'] ?? _currentHeaders['user-agent'],
      playbackRate: _playbackRate,
    );

    if (!_isCurrentEpisode(request)) return;
    _resolvingSource = false;

    // 原生断点启动：若存在有效历史断点，直接通过 mpv 原生 start 参数拉取目标切片
    // 从根本上规避起播先下载 0 秒分片再跳转的画面滞留与回滚 (规范 6.3)
    final startOffset = (_pendingResumePosition != null && _pendingResumePosition!.inSeconds > 3)
        ? _pendingResumePosition
        : null;
    await _player.open(
      Media(
        openTarget,
        httpHeaders: _currentHeaders.isNotEmpty ? _currentHeaders : null,
        start: startOffset,
      ),
    );
    if (!_isCurrentEpisode(request)) return;
    await applyPlaybackRateWithAvSync(_player, _playbackRate);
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

  /// 后台静默加载弹幕：Priority 1 (直链自带) -> Priority 2 (本地弹幕插件如《dm盒子》) -> Priority 3 (弹弹play双擎网关)
  Future<void> _loadDanmaku() async {
    final episodeIndex = _currentEpIndex;
    final epTitle = widget.episodes != null && _currentEpIndex < widget.episodes!.length
        ? widget.episodes![_currentEpIndex]['title'] ?? widget.title
        : widget.title;

    final currentUrl = _currentTrack?.url ?? widget.videoUrl;
    final matchResult = await DanmakuPluginProvider.instance.loadDanmaku(
      videoUrl: currentUrl,
      seriesTitle: widget.title,
      episodeTitle: epTitle,
    );

    if (mounted && episodeIndex == _currentEpIndex && matchResult != null && matchResult.items.isNotEmpty) {
      setState(() => _danmakuList = matchResult.items);
      _showOsd(text: '${matchResult.sourceLabel}已装载 ${matchResult.items.length} 条弹幕', icon: Icons.comment);
    }
  }

  void _switchTrack(M3u8Track track) async {
    final request = _episodeRequest;
    if (request == null || _currentTrack?.url == track.url) return;
    _showOsd(text: '切换至: ' + track.label, icon: Icons.high_quality);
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
      userAgent: _currentHeaders['User-Agent'] ?? _currentHeaders['user-agent'],
      playbackRate: _playbackRate);
    if (!_isCurrentEpisode(request)) return false;
    _resolvingSource = false;
    await _player.open(Media(
      resolved.url, httpHeaders: resolved.headers,
      start: curPos > Duration.zero ? curPos : null,
    ));
    if (!_isCurrentEpisode(request)) return false;
    await applyPlaybackRateWithAvSync(_player, _playbackRate);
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
        setState(() {
          _showControls = false;
          _focusOnControls = false;
        });
        if (_keyboardFocusNode.canRequestFocus) {
          _keyboardFocusNode.requestFocus();
        }
      }
    });
  }

  void _focusControls({FocusNode? defaultNode}) {
    if (!_showControls) {
      setState(() => _showControls = true);
    }
    setState(() => _focusOnControls = true);
    _startHideTimer(const Duration(seconds: 8));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = defaultNode ?? _playPauseFocusNode;
      if (target.canRequestFocus) {
        target.requestFocus();
      }
    });
  }

  void _unfocusControls() {
    setState(() => _focusOnControls = false);
    if (_keyboardFocusNode.canRequestFocus) {
      _keyboardFocusNode.requestFocus();
    }
    _startHideTimer();
  }

  KeyEventResult _handleTopBarKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.arrowDown) {
      // 遥控器核心导航：顶部栏向下移动进入播放进度条
      _progressBarFocusNode.requestFocus();
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      // 顶部栏已是最顶层，拦截向上键防止穿透，保持当前控件聚焦，绝不误触关闭控制栏
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }

    // 🚀 顶部栏横向定向寻焦闭环（彻底解决跨越大标题无法选到返回键的问题）
    if (key == LogicalKeyboardKey.arrowRight) {
      if (node == _topBackFocusNode) {
        // 从左上角返回按钮跨越中间大标题，跳跃聚焦到右侧第一个可用按钮
        if (_topPipFocusNode.canRequestFocus) {
          _topPipFocusNode.requestFocus();
        } else if (_topCastFocusNode.canRequestFocus) {
          _topCastFocusNode.requestFocus();
        } else if (_danmakuFocusNode.canRequestFocus) {
          _danmakuFocusNode.requestFocus();
        } else {
          _moreSettingsFocusNode.requestFocus();
        }
        _startHideTimer(const Duration(seconds: 8));
        return KeyEventResult.handled;
      } else if (node == _topPipFocusNode) {
        _topCastFocusNode.requestFocus();
        _startHideTimer(const Duration(seconds: 8));
        return KeyEventResult.handled;
      } else if (node == _topCastFocusNode) {
        _danmakuFocusNode.requestFocus();
        _startHideTimer(const Duration(seconds: 8));
        return KeyEventResult.handled;
      } else if (node == _danmakuFocusNode) {
        _fitFocusNode.requestFocus();
        _startHideTimer(const Duration(seconds: 8));
        return KeyEventResult.handled;
      } else if (node == _fitFocusNode) {
        _moreSettingsFocusNode.requestFocus();
        _startHideTimer(const Duration(seconds: 8));
        return KeyEventResult.handled;
      } else if (node == _moreSettingsFocusNode) {
        // 最右侧按钮按向右键：环形回到左上角返回按钮
        _topBackFocusNode.requestFocus();
        _startHideTimer(const Duration(seconds: 8));
        return KeyEventResult.handled;
      }
    }

    if (key == LogicalKeyboardKey.arrowLeft) {
      if (node == _moreSettingsFocusNode) {
        _fitFocusNode.requestFocus();
        _startHideTimer(const Duration(seconds: 8));
        return KeyEventResult.handled;
      } else if (node == _fitFocusNode) {
        _danmakuFocusNode.requestFocus();
        _startHideTimer(const Duration(seconds: 8));
        return KeyEventResult.handled;
      } else if (node == _danmakuFocusNode) {
        _topCastFocusNode.requestFocus();
        _startHideTimer(const Duration(seconds: 8));
        return KeyEventResult.handled;
      } else if (node == _topCastFocusNode) {
        if (_topPipFocusNode.canRequestFocus) {
          _topPipFocusNode.requestFocus();
        } else {
          // 小窗未渲染时：直接跨越大标题聚焦左上角返回按钮
          _topBackFocusNode.requestFocus();
        }
        _startHideTimer(const Duration(seconds: 8));
        return KeyEventResult.handled;
      } else if (node == _topPipFocusNode) {
        // 从小窗按钮按向左键：跨越大标题，直接聚焦左上角返回按钮！
        _topBackFocusNode.requestFocus();
        _startHideTimer(const Duration(seconds: 8));
        return KeyEventResult.handled;
      } else if (node == _topBackFocusNode) {
        // 在左上角返回按钮按向左键：环形跳转到最右侧的更多设置按钮
        _moreSettingsFocusNode.requestFocus();
        _startHideTimer(const Duration(seconds: 8));
        return KeyEventResult.handled;
      }
    }

    _startHideTimer(const Duration(seconds: 8));
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleControlBarKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      // 遥控器核心导航：底栏按钮向上导航进入播放进度条
      _progressBarFocusNode.requestFocus();
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      // 已经在底栏最下排，拦截向下键以阻止事件冒泡到顶层触发音量减小
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }
    _startHideTimer(const Duration(seconds: 8));
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleProgressBarKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.arrowUp) {
      // 遥控器核心导航：从进度条向上导航进入头顶顶部栏
      final percent = (_duration.inMilliseconds > 0)
          ? (_position.inMilliseconds / _duration.inMilliseconds)
          : 0.0;
      if (percent < 0.5) {
        // 播放进度在前 50%（屏幕左侧）：向上直接聚焦左上角返回按钮！
        _topBackFocusNode.requestFocus();
      } else {
        // 播放进度在后 50%（屏幕右侧）：向上聚焦右侧第一个可用按钮
        if (_topPipFocusNode.canRequestFocus) {
          _topPipFocusNode.requestFocus();
        } else if (_topCastFocusNode.canRequestFocus) {
          _topCastFocusNode.requestFocus();
        } else if (_danmakuFocusNode.canRequestFocus) {
          _danmakuFocusNode.requestFocus();
        } else {
          _topBackFocusNode.requestFocus();
        }
      }
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _playPauseFocusNode.requestFocus();
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.mediaRewind) {
      final target = _position - const Duration(seconds: 10);
      final clamped = target < Duration.zero ? Duration.zero : target;
      _userSeek(clamped);
      _showOsd(
        text: '${_formatDuration(clamped)} / ${_formatDuration(_duration)}',
        icon: Icons.fast_rewind,
      );
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.mediaFastForward) {
      final target = _position + const Duration(seconds: 10);
      final clamped = target > _duration ? _duration : target;
      _userSeek(clamped);
      _showOsd(
        text: '${_formatDuration(clamped)} / ${_formatDuration(_duration)}',
        icon: Icons.fast_forward,
      );
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      _player.playOrPause();
      _showOsd(
        text: _isPlaying ? '暂停' : '播放',
        icon: _isPlaying ? Icons.pause : Icons.play_arrow,
      );
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }

    _startHideTimer(const Duration(seconds: 8));
    return KeyEventResult.ignored;
  }

  void _cyclePlaybackRate() {
    const rates = [0.75, 1.0, 1.25, 1.5, 2.0, 3.0];
    final idx = rates.indexOf(_playbackRate);
    final nextRate = (idx == -1 || idx >= rates.length - 1) ? rates.first : rates[idx + 1];
    setState(() => _playbackRate = nextRate);
    unawaited(applyPlaybackRateWithAvSync(_player, nextRate));
    _showOsd(text: '${nextRate}x 倍速', icon: Icons.speed);
  }

  void _cycleQualityTrack() {
    if (_m3u8Tracks.isEmpty) return;
    final curIdx = _m3u8Tracks.indexWhere((t) => t.url == _currentTrack?.url);
    final nextIdx = (curIdx == -1 || curIdx >= _m3u8Tracks.length - 1) ? 0 : curIdx + 1;
    _switchTrack(_m3u8Tracks[nextIdx]);
  }

  void _cycleFitMode() {
    setState(() {
      if (_fitMode == BoxFit.contain) {
        _fitMode = BoxFit.cover;
        _showOsd(text: '铺满裁剪消除黑边', icon: Icons.aspect_ratio);
      } else if (_fitMode == BoxFit.cover) {
        _fitMode = BoxFit.fill;
        _showOsd(text: '强制拉伸', icon: Icons.aspect_ratio);
      } else {
        _fitMode = BoxFit.contain;
        _showOsd(text: '默认比例保持黑边', icon: Icons.aspect_ratio);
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
    if (widget.episodes != null && _currentEpIndex + 1 < widget.episodes!.length) {
      final nextIdx = _currentEpIndex + 1;
      final nextEp = widget.episodes![nextIdx];
      _showOsd(
        text: '即将自动连播: ${nextEp['title'] ?? '第${nextIdx + 1}集'}',
        icon: Icons.skip_next_rounded,
      );
      _switchEpisode(nextIdx);
    } else {
      _showOsd(text: '已播放完毕全部剧集', icon: Icons.done_all_rounded);
    }
  }

  /// 静默增量记录断点历史 (规范 6.3: 处于断点恢复就绪对齐期间严禁写入，避免 0 秒覆写)
  void _recordHistoryQuietly() {
    if (_isResumePending) return;
    // 防冲刷保护：若原本有历史断点，且当前播放进度远落后于断点，说明正处于重载或前序未对齐阶段，禁止写入
    final target = _pendingResumePosition ?? _initialResumeTarget;
    if (target != null && target.inSeconds > 3 && _position.inSeconds < (target.inSeconds - 5)) {
      return;
    }
    if (_position.inSeconds > 3 && widget.detailUrl != null) {
      final epTitle = widget.episodes != null && _currentEpIndex < widget.episodes!.length
          ? widget.episodes![_currentEpIndex]['title'] ?? widget.title
          : widget.title;
      String effectiveSeries = widget.title;
      if (epTitle.isNotEmpty && effectiveSeries.endsWith(' - $epTitle')) {
        effectiveSeries = effectiveSeries.substring(0, effectiveSeries.length - (' - $epTitle').length).trim();
      }
      final rTitle = widget.ruleTitle ?? '';
      if (rTitle.isNotEmpty) {
        if (effectiveSeries.toLowerCase() == rTitle.toLowerCase() && epTitle.isNotEmpty && epTitle.toLowerCase() != rTitle.toLowerCase()) {
          effectiveSeries = epTitle;
        } else if (effectiveSeries.startsWith('$rTitle · ')) {
          effectiveSeries = effectiveSeries.substring('$rTitle · '.length).trim();
        } else if (effectiveSeries.startsWith('$rTitle - ')) {
          effectiveSeries = effectiveSeries.substring('$rTitle - '.length).trim();
        }
      }

      AppDatabase.instance.recordHistory(
        ruleTitle: widget.ruleTitle ?? '未知规则',
        seriesTitle: effectiveSeries.isNotEmpty ? effectiveSeries : widget.title,
        episodeTitle: epTitle,
        detailUrl: widget.detailUrl!,
        videoUrl: _currentTrack?.url ?? widget.videoUrl,
        progress: _position.inSeconds,
        duration: _duration.inSeconds,
      );
    }
  }

  /// 弹幕设置浮层 (字号、透明度、开关)
  void _showDanmakuSettingsSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final theme = Theme.of(context);
            return Container(
              decoration: BoxDecoration(
                color: theme.cardColor,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
              ),
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: Colors.grey.withOpacity(0.3),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          '弹幕偏好设置',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        Switch(
                          value: _danmakuEnabled,
                          onChanged: (val) {
                            setState(() => _danmakuEnabled = val);
                            setSheetState(() {});
                          },
                        ),
                      ],
                    ),
                    const Divider(height: 20),
                    Row(
                      children: [
                        const Text('字号大小', style: TextStyle(fontSize: 13)),
                        Expanded(
                          child: Slider(
                            value: _danmakuFontSize,
                            min: 11.0,
                            max: 24.0,
                            divisions: 13,
                            label: '${_danmakuFontSize.toInt()}px',
                            onChanged: _danmakuEnabled
                                ? (val) {
                                    setState(() => _danmakuFontSize = val);
                                    setSheetState(() {});
                                  }
                                : null,
                          ),
                        ),
                        Text('${_danmakuFontSize.toInt()}px', style: const TextStyle(fontSize: 12)),
                      ],
                    ),
                    Row(
                      children: [
                        const Text('不透明度', style: TextStyle(fontSize: 13)),
                        Expanded(
                          child: Slider(
                            value: _danmakuOpacity,
                            min: 0.2,
                            max: 1.0,
                            divisions: 8,
                            label: '${(_danmakuOpacity * 100).toInt()}%',
                            onChanged: _danmakuEnabled
                                ? (val) {
                                    setState(() => _danmakuOpacity = val);
                                    setSheetState(() {});
                                  }
                                : null,
                          ),
                        ),
                        Text('${(_danmakuOpacity * 100).toInt()}%', style: const TextStyle(fontSize: 12)),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// 小屏幕 / 竖屏播放更多设置面板 (画质清晰度、播放倍速、画面比例、快捷开关)
  void _showPlayerMoreSettingsSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final theme = Theme.of(context);
            return Container(
              decoration: BoxDecoration(
                color: theme.cardColor,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
              ),
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
              child: SafeArea(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 14),
                          decoration: BoxDecoration(
                            color: Colors.grey.withOpacity(0.3),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const Text(
                        '播放与画质设置',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.download_for_offline_rounded),
                        title: const Text('离线缓存下载', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                        subtitle: const Text('下载当前影片以便脱机无网播放', style: TextStyle(fontSize: 11)),
                        trailing: const Icon(Icons.chevron_right, size: 20),
                        onTap: () {
                          Navigator.pop(ctx);
                          _handleDownloadAction(context);
                        },
                      ),
                      const Divider(),
                      const SizedBox(height: 8),

                      // 1. 画质清晰度选择 (多清晰度轨道)
                      if (_m3u8Tracks.isNotEmpty) ...[
                        Row(
                          children: [
                            const Text('清晰度', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                            const Spacer(),
                            Text(
                              _currentTrack?.label ?? '默认',
                              style: TextStyle(fontSize: 12, color: theme.colorScheme.primary),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: _m3u8Tracks.map((t) {
                              final isCur = t.url == _currentTrack?.url;
                              return Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(t.label, style: const TextStyle(fontSize: 12)),
                                  selected: isCur,
                                  onSelected: (_) {
                                    _switchTrack(t);
                                    Navigator.pop(ctx);
                                  },
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Divider(height: 1),
                        const SizedBox(height: 14),
                      ],

                      // 2. 播放倍速
                      Row(
                        children: [
                          const Text('播放倍速', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                          const Spacer(),
                          Text(
                            '${_playbackRate}x',
                            style: TextStyle(fontSize: 12, color: theme.colorScheme.primary),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0].map((rate) {
                            final isCur = _playbackRate == rate;
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text('${rate}x', style: const TextStyle(fontSize: 12)),
                                selected: isCur,
                                onSelected: (_) {
                                  setState(() => _playbackRate = rate);
                                  unawaited(applyPlaybackRateWithAvSync(_player, rate));
                                  _showOsd(text: '${rate}x 倍速', icon: Icons.speed);
                                  setSheetState(() {});
                                },
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Divider(height: 1),
                      const SizedBox(height: 14),

                      // 3. 画面比例
                      const Text('画面比例', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: ChoiceChip(
                              label: const Center(child: Text('默认比例', style: TextStyle(fontSize: 12))),
                              selected: _fitMode == BoxFit.contain,
                              onSelected: (_) {
                                setState(() => _fitMode = BoxFit.contain);
                                setSheetState(() {});
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ChoiceChip(
                              label: const Center(child: Text('铺满裁剪', style: TextStyle(fontSize: 12))),
                              selected: _fitMode == BoxFit.cover,
                              onSelected: (_) {
                                setState(() => _fitMode = BoxFit.cover);
                                setSheetState(() {});
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ChoiceChip(
                              label: const Center(child: Text('强制拉伸', style: TextStyle(fontSize: 12))),
                              selected: _fitMode == BoxFit.fill,
                              onSelected: (_) {
                                setState(() => _fitMode = BoxFit.fill);
                                setSheetState(() {});
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      const Divider(height: 1),
                      const SizedBox(height: 14),

                      // 4. 高级与快捷操作
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          TextButton.icon(
                            onPressed: () {
                              Navigator.pop(ctx);
                              _showDanmakuSettingsSheet();
                            },
                            icon: const Icon(Icons.tune_rounded, size: 18),
                            label: const Text('弹幕设置'),
                          ),
                          TextButton.icon(
                            onPressed: () {
                              Navigator.pop(ctx);
                              _enterInAppMiniWindow();
                            },
                            icon: const Icon(Icons.picture_in_picture_alt_rounded, size: 18),
                            label: const Text('应用内小窗'),
                          ),
                          if (_systemPipSupported)
                            TextButton.icon(
                              onPressed: () {
                                Navigator.pop(ctx);
                                VideoPipManager.instance.enterSystemPip();
                              },
                              icon: const Icon(Icons.picture_in_picture_rounded, size: 18),
                              label: const Text('系统画中画'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  // --- 手势交互处理 (深度对齐海阔视界原生 GestureVideoPlayer 规范) ---
  double _verticalAccumulatedDelta = 0.0;
  double _horizontalAccumulatedDelta = 0.0;
  bool _isRealDragging = false;
  TapDownDetails? _doubleTapDetails;

  void _handleVerticalDragStart(DragStartDetails details, double screenWidth) {
    if (_isLocked) return;
    _dragStartY = details.localPosition.dy;
    _verticalAccumulatedDelta = 0.0;
    _isRealDragging = false;
    if (details.localPosition.dx < screenWidth / 2) {
      _dragMode = 'left'; // 左侧调亮度
    } else {
      _dragMode = 'right'; // 右侧调音量
    }
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details, double screenHeight) {
    if (_isLocked || _dragMode == 'none') return;
    _verticalAccumulatedDelta += (details.primaryDelta ?? 0.0).abs();
    if (_verticalAccumulatedDelta < 12.0) return;
    _isRealDragging = true;
    final deltaY = _dragStartY - details.localPosition.dy;
    final ratio = deltaY / (screenHeight * 0.75);

    if (_dragMode == 'left') {
      final newBrightness = (_brightness + ratio).clamp(0.01, 1.0);
      setState(() => _brightness = newBrightness);
      if (!kIsWeb && Platform.isAndroid) {
        _windowChannel.invokeMethod('setBrightness', {'brightness': newBrightness}).catchError((_) {});
      }
      _showOsd(
        text: '亮度 ${(newBrightness * 100).toInt()}%',
        icon: Icons.brightness_6,
      );
    } else if (_dragMode == 'right') {
      final newVol = (_volume + ratio * 100.0).clamp(0.0, 100.0);
      _volume = newVol;
      _player.setVolume(newVol);
      _showOsd(
        text: '音量 ${newVol.toInt()}%',
        icon: newVol == 0 ? Icons.volume_off : Icons.volume_up,
      );
    }
    _dragStartY = details.localPosition.dy;
  }

  void _handleHorizontalDragStart(DragStartDetails details) {
    if (_isLocked) return;
    _dragMode = 'horizontal';
    _dragStartX = details.localPosition.dx;
    _horizontalAccumulatedDelta = 0.0;
    _isRealDragging = false;
    _seekTarget = _position;
  }

  void _handleHorizontalDragUpdate(DragUpdateDetails details, double screenWidth) {
    if (_isLocked || _dragMode != 'horizontal') return;
    _horizontalAccumulatedDelta += (details.primaryDelta ?? 0.0).abs();
    if (_horizontalAccumulatedDelta < 12.0) return;
    _isRealDragging = true;
    final deltaX = details.localPosition.dx - _dragStartX;
    // 智能加速度滑动算法 (对齐海阔原生：短距离平滑精细，大幅度滑动快速穿越)
    final progressFactor = (deltaX.abs() > screenWidth * 0.3) ? 180 : 90;
    final secondsDelta = (deltaX / screenWidth * progressFactor).toInt();
    final target = _position + Duration(seconds: secondsDelta);
    _seekTarget = target < Duration.zero ? Duration.zero : (target > _duration ? _duration : target);

    final sign = secondsDelta >= 0 ? '+' : '';
    _showOsd(
      text: '[$sign$secondsDelta秒] ${_formatDuration(_seekTarget)} / ${_formatDuration(_duration)}',
      icon: secondsDelta >= 0 ? Icons.fast_forward : Icons.fast_rewind,
    );
  }

  void _handleDragEnd(DragEndDetails details) {
    if (_isRealDragging) {
      if (_dragMode == 'horizontal' && !_isLocked) {
        _userSeek(_seekTarget);
      }
      _startHideTimer();
    }
    _dragMode = 'none';
    _isRealDragging = false;
    _verticalAccumulatedDelta = 0.0;
    _horizontalAccumulatedDelta = 0.0;
  }

  /// 海阔视界原生三区双击交互 (DoubleTapArea: 左侧快退 / 右侧快进 / 中间播放暂停)
  void _handleDoubleTap([double? screenWidth]) {
    if (_isLocked) return;
    final w = screenWidth ?? (mounted ? MediaQuery.of(context).size.width : 1080.0);
    final dx = _doubleTapDetails?.localPosition.dx ?? (w * 0.5);
    final leftBound = w * 0.28;
    final rightBound = w * 0.72;

    if (dx < leftBound) {
      // 左侧双击：快退 10 秒
      final target = _position - const Duration(seconds: 10);
      _userSeek(target < Duration.zero ? Duration.zero : target);
      _showOsd(text: '快退 10 秒', icon: Icons.replay_10);
      _startHideTimer();
    } else if (dx > rightBound) {
      // 右侧双击：快进 10 秒
      final target = _position + const Duration(seconds: 10);
      _userSeek(target > _duration ? _duration : target);
      _showOsd(text: '快进 10 秒', icon: Icons.forward_10);
      _startHideTimer();
    } else {
      // 中间双击：播放 / 暂停切换
      _player.playOrPause();
      _showOsd(
        text: _isPlaying ? '暂停' : '播放',
        icon: _isPlaying ? Icons.pause : Icons.play_arrow,
      );
      if (!_isPlaying) {
        _hideControlsTimer?.cancel();
      } else {
        _startHideTimer();
      }
    }
  }

  void _handleLongPressStart(LongPressStartDetails details) {
    if (_isLocked) return;
    _isLongPressing2x = true;
    unawaited(applyPlaybackRateWithAvSync(_player, 2.0));
    _showOsd(text: '2.0X 倍速播放中', icon: Icons.speed);
  }

  void _handleLongPressEnd(LongPressEndDetails details) {
    if (_isLongPressing2x) {
      _isLongPressing2x = false;
      unawaited(applyPlaybackRateWithAvSync(_player, _playbackRate));
      _showOsd(text: '恢复播放 (${_playbackRate}X)', icon: Icons.play_arrow);
    }
  }

  void _handleLongPressCancel() {
    if (_isLongPressing2x) {
      _isLongPressing2x = false;
      unawaited(applyPlaybackRateWithAvSync(_player, _playbackRate));
    }
  }

  /// 遭遇播放流受阻 (如 403 / auth_key 过期) 时，自动重新求值 lazyRule 刷新凭据 (对齐海阔 Android 原生脱机自愈规范)
  Future<bool> _trySelfHealWithFreshLazyUrl() async {
    if (_hasRetriedLazyResolve || widget.ruleTitle == null) return false;
    _hasRetriedLazyResolve = true;

    String? originalTarget;
    if (widget.episodes != null && _currentEpIndex >= 0 && _currentEpIndex < widget.episodes!.length) {
      originalTarget = widget.episodes![_currentEpIndex]['url'];
    } else {
      originalTarget = widget.videoUrl;
    }

    if (originalTarget == null || originalTarget.isEmpty) return false;

    // 若目标包含多线路 JSON 载荷，定位当前活跃线路的真实脚本 URL
    String evalTarget = originalTarget;
    final entries = HikerActionParser.parsePlaybackPayload(originalTarget);
    if (entries.isNotEmpty) {
      final trackIndex = (_currentTrack != null)
          ? _m3u8Tracks.indexOf(_currentTrack!)
          : 0;
      final safeIdx = (trackIndex >= 0 && trackIndex < entries.length) ? trackIndex : 0;
      evalTarget = entries[safeIdx].rawUrl ?? entries[safeIdx].url;
    }

    final scriptAction = HikerActionParser.parseScriptAction(evalTarget);
    if (scriptAction == null) return false;

    debugPrint('[PlayerPage] 触发短效凭据自动自愈刷新: ${widget.title}');
    if (mounted) {
      _showOsd(text: '⚡ 检测到播放受阻，正在自动刷新凭证...', icon: Icons.refresh_rounded);
    }

    try {
      final request = _episodeRequest;
      if (request == null) return false;
      final resolved = await resolveHikerMediaAction(
        evalTarget,
        ruleTitle: widget.ruleTitle,
        detailUrl: widget.detailUrl,
        position: _currentEpIndex,
        cancelled: request.future,
      );
      if (resolved != null && _isCurrentEpisode(request)) {
        _showOsd(text: '⚡ 凭据刷新就绪，正在恢复播放', icon: Icons.flash_on);
        final currentPos = _position > Duration.zero ? _position : _pendingResumePosition;
        await _initPlayer(resolved, inheritPosition: currentPos);
        return true;
      }
    } catch (e) {
      debugPrint('[PlayerPage] 凭据自动自愈异常: $e');
    }
    return false;
  }

  Future<bool> _tryFailoverToBackup() async {
    final request = _episodeRequest;
    if (request == null || !_isCurrentEpisode(request)) return false;
    if (_currentTrack != null) _failedTrackUrls.add(_currentTrack!.url);
    for (final track in List<M3u8Track>.of(_m3u8Tracks)) {
      if (!_failedTrackUrls.add(track.url)) continue;
      _showOsd(text: '⚡ 当前画质受阻，已切换至 ' + track.label, icon: Icons.shuffle);
      if (await _openAlternateTrack(track, request)) return true;
      if (!_isCurrentEpisode(request)) return false;
    }

    if (widget.episodes == null || _currentEpIndex < 0 || _currentEpIndex >= widget.episodes!.length) {
      return false;
    }
    final ep = widget.episodes![_currentEpIndex];
    if (ep['backupSources'] != null) {
      try {
        final rawBackups = jsonDecode(ep['backupSources']!) as List;
        final backups = rawBackups.where((b) {
          final u = b['url']?.toString().trim() ?? '';
          return u.isNotEmpty && !_failedTrackUrls.contains(u) && u != _resolvedPlayUrl;
        }).toList();
        if (_currentBackupIndex < backups.length) {
          final nextSource = backups[_currentBackupIndex];
          final nextUrl = nextSource['url']?.toString() ?? '';
          if (nextUrl.isNotEmpty) {
            _currentBackupIndex++;
            final sourceName = nextSource['name'] ?? nextSource['title'] ?? '备用线路';
            _showOsd(text: '⚡ 主源受阻，已自动平滑切换至 $sourceName', icon: Icons.shuffle);
            await Future.delayed(const Duration(milliseconds: 350));
            if (!_isCurrentEpisode(request)) return false;
            final currentPos = _position > Duration.zero ? _position : _pendingResumePosition;
            _initPlayer(nextUrl, inheritPosition: currentPos);
            return true;
          }
        }
      } catch (_) {}
    }
    return false;
  }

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

  String _formatPlaybackError(String rawErr, String? playUrl) {
    final trimmed = rawErr.trim();
    final lower = trimmed.toLowerCase();
    final urlLower = (playUrl ?? '').toLowerCase();
    if (lower.contains('.html') || lower.contains('.htm') || lower.contains('qkwplay') ||
        urlLower.contains('.html') || urlLower.contains('.htm') || urlLower.contains('qkwplay')) {
      return '当前线路该集源站暂无直链数据，建议返回详情页切换至其他线路（推荐【全看秒播源】、【超清源】等）。';
    }
    if (lower.contains('source ip is forbidden') || lower.contains('ip is forbidden')) {
      return '播放源拒绝访问：当前网络出口 IP 受限或受节点风控，请尝试关闭代理/梯子后重试。';
    }
    if (lower.contains('403') || lower.contains('forbidden')) {
      return '播放源拒绝访问 (403)：鉴权已过期或受防盗链限制，请返回刷新详情页或切换其他片源。';
    }
    if (lower.contains('404') || lower.contains('not found')) {
      return '视频资源不存在 (404)，请尝试切换其他线路或片源。';
    }
    if (lower.startsWith('failed to open')) {
      return '源站视频文件不存在或临时直链已失效（加载受阻），建议重试加载或切换其他线路。';
    }
    if (lower.contains('timed out') || lower.contains('timeout') || lower.contains('connection')) {
      return '网络连接超时或被重置，请检查网络或切换其他片源。';
    }
    return trimmed.isNotEmpty ? trimmed : '媒体流加载失败';
  }

  void _retryCurrentEpisode() async {
    _hasRetriedLazyResolve = false;
    _currentBackupIndex = 0;
    _failedTrackUrls.clear();
    setState(() {
      _playbackError = null;
      _isBuffering = true;
      _hasRenderedFirstFrame = false;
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
      _initialResumeTarget = null;
      _isResumePending = false;
      _hasAppliedResume = false;
      _firstShortDurationAt = null;
      _hasRenderedFirstFrame = false;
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
    try {
      final existingTasks = await AppDatabase.instance.getAllDownloads();
      if (!mounted) return;
      final map = <String, String>{};
      for (final t in existingTasks) {
        if (t['series_title'] == widget.title) {
          final ep = t['episode_title'] as String?;
          final status = t['status'] as String?;
          if (ep != null && status != null) {
            map[ep] = status;
          }
        }
      }
      setState(() {
        _downloadStatusMap = map;
      });
    } catch (e) {
      debugPrint('[PlayerPage] 读取下载任务列表失败: $e');
    }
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
  Future<bool> _downloadEpisodeAtIndex(int epIndex, {bool showToast = true}) async {
    final epTitle = (widget.episodes != null && epIndex < widget.episodes!.length)
        ? (widget.episodes![epIndex]['title'] ?? '第${epIndex + 1}集')
        : '正片';
    final targetUrl = (epIndex == _currentEpIndex)
        ? (_resolvedPlayUrl ?? _currentTrack?.url ?? widget.videoUrl)
        : (widget.episodes != null && epIndex < widget.episodes!.length
            ? (widget.episodes![epIndex]['url'] ?? widget.videoUrl)
            : widget.videoUrl);

    final taskId = '${widget.ruleTitle ?? "default"}_${widget.title}_$epTitle'
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

    try {
      await DownloadService.instance.enqueueTask(
        id: taskId,
        ruleTitle: widget.ruleTitle ?? '默认规则',
        seriesTitle: widget.title,
        episodeTitle: epTitle,
        videoUrl: targetUrl,
      );
      if (showToast) {
        _showOsd(text: '已加入离线缓存: $epTitle', icon: Icons.download_done_rounded);
      }
      return true;
    } catch (e) {
      if (showToast) {
        _showOsd(text: '添加离线缓存失败: $e', icon: Icons.error_outline);
      }
      return false;
    }
  }

  /// 批量开始下载选中的剧集 (对齐 Electron handleConfirmDownload)
  Future<void> _startBatchDownload() async {
    if (_selectedDownloadIndices.isEmpty) return;
    setState(() => _isEnqueueingBatch = true);

    final sortedIndices = _selectedDownloadIndices.toList()..sort();
    int successCount = 0;

    for (final idx in sortedIndices) {
      final success = await _downloadEpisodeAtIndex(idx, showToast: false);
      if (success) successCount++;
    }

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

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (d.inHours > 0) {
      return '${d.inHours}:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }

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
    _progressBarFocusNode.dispose();
    _playPauseFocusNode.dispose();
    _episodesFocusNode.dispose();
    _speedFocusNode.dispose();
    _qualityFocusNode.dispose();
    _fitFocusNode.dispose();
    _danmakuFocusNode.dispose();
    _moreSettingsFocusNode.dispose();
    _prevEpFocusNode.dispose();
    _nextEpFocusNode.dispose();
    _rewindFocusNode.dispose();
    _fastForwardFocusNode.dispose();
    _topBackFocusNode.dispose();
    _topPipFocusNode.dispose();
    _topCastFocusNode.dispose();

    if (!kIsWeb && Platform.isAndroid) {
      _windowChannel.invokeMethod('resetBrightness').catchError((_) {});
    }

    // 脱机静默记录足迹 (规范 6.3: 处于断点恢复就绪对齐期间严禁记录，避免用户未完全加载即退出将历史覆写成 0 秒)
    final resumeTarget = _pendingResumePosition ?? _initialResumeTarget;
    final canSave = !_isResumePending &&
        _position.inSeconds > 5 &&
        (resumeTarget == null || _position.inSeconds >= (resumeTarget.inSeconds - 5)) &&
        widget.detailUrl != null;
    if (canSave) {
      final epTitle = widget.episodes != null && _currentEpIndex < widget.episodes!.length
          ? widget.episodes![_currentEpIndex]['title'] ?? widget.title
          : widget.title;
      String effectiveSeries = widget.title;
      if (epTitle.isNotEmpty && effectiveSeries.endsWith(' - $epTitle')) {
        effectiveSeries = effectiveSeries.substring(0, effectiveSeries.length - (' - $epTitle').length).trim();
      }
      final rTitle = widget.ruleTitle ?? '';
      if (rTitle.isNotEmpty) {
        if (effectiveSeries.toLowerCase() == rTitle.toLowerCase() && epTitle.isNotEmpty && epTitle.toLowerCase() != rTitle.toLowerCase()) {
          effectiveSeries = epTitle;
        } else if (effectiveSeries.startsWith('$rTitle · ')) {
          effectiveSeries = effectiveSeries.substring('$rTitle · '.length).trim();
        } else if (effectiveSeries.startsWith('$rTitle - ')) {
          effectiveSeries = effectiveSeries.substring('$rTitle - '.length).trim();
        }
      }

      AppDatabase.instance.recordHistory(
        ruleTitle: widget.ruleTitle ?? '未知规则',
        seriesTitle: effectiveSeries.isNotEmpty ? effectiveSeries : widget.title,
        episodeTitle: epTitle,
        detailUrl: widget.detailUrl!,
        videoUrl: _currentTrack?.url ?? widget.videoUrl,
        progress: _position.inSeconds,
        duration: _duration.inSeconds,
      );

      // 云端协同：仅上报微量高价值播放接力指针（~300字节），大历史与大文件留在本地与私有WebDAV
      CloudHandoffService.instance.reportPlaybackPointer(
        seriesTitle: effectiveSeries.isNotEmpty ? effectiveSeries : widget.title,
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
      MagnetStreamingManager.instance.stopTask();
    }
    super.dispose();
  }

  Widget _buildLoadingStage() {
    final epTitle = widget.episodes != null &&
            _currentEpIndex >= 0 &&
            _currentEpIndex < widget.episodes!.length
        ? widget.episodes![_currentEpIndex]['title'] ?? widget.title
        : widget.title;
    final cleanTitle = HikerRichText.getPlainText(epTitle).trim();
    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withOpacity(0.08),
              border: Border.all(
                color: Colors.white.withOpacity(0.18),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.white.withOpacity(0.06),
                  blurRadius: 18,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: const Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: Colors.white,
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            cleanTitle.isNotEmpty ? cleanTitle : widget.title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 8),
          Text(
            _resolvingSource ? '正在解析媒体直链与防盗链凭据...' : '正在建立流媒体直连播放通道...',
            style: TextStyle(
              color: Colors.white.withOpacity(0.65),
              fontSize: 12,
            ),
          ),
        ],
      ),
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
      if (_focusOnControls) {
        _unfocusControls();
        return false;
      }
      setState(() {
        _showControls = false;
        _focusOnControls = false;
      });
      _hideControlsTimer?.cancel();
      if (_keyboardFocusNode.canRequestFocus) {
        _keyboardFocusNode.requestFocus();
      }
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
            if (event is! KeyDownEvent) return;
            final key = event.logicalKey;

            // 1. 确定键 / 播放暂停 (遥控器 OK / Select / Enter / Space / MediaPlayPause)
            if (key == LogicalKeyboardKey.select ||
                key == LogicalKeyboardKey.enter ||
                key == LogicalKeyboardKey.numpadEnter ||
                key == LogicalKeyboardKey.space ||
                key == LogicalKeyboardKey.keyK ||
                key == LogicalKeyboardKey.mediaPlayPause) {
              if (!_showControls) {
                // TV 端核心体验：遥控器黑屏状态下点按 OK 键，优先唤醒控制栏并激活底栏焦点态
                _focusControls(defaultNode: _playPauseFocusNode);
              } else {
                // 🛡️ 控制栏已展开状态下：若焦点已经在底栏按钮组中，绝对不要在顶层拦截并强制 playOrPause
                if (_focusOnControls) {
                  return;
                }
                _player.playOrPause();
                _showOsd(
                  text: _isPlaying ? '暂停' : '播放',
                  icon: _isPlaying ? Icons.pause : Icons.play_arrow,
                );
                if (!_isPlaying) {
                  _hideControlsTimer?.cancel();
                } else {
                  _startHideTimer();
                }
              }
            }
            // 2. 遥控器专属媒体按键
            else if (key == LogicalKeyboardKey.mediaPlay) {
              _player.play();
              _showOsd(text: '播放', icon: Icons.play_arrow);
              _startHideTimer();
            } else if (key == LogicalKeyboardKey.mediaPause) {
              _player.pause();
              _showOsd(text: '暂停', icon: Icons.pause);
              _hideControlsTimer?.cancel();
            }
            // 3. 遥控器菜单键 (Menu / ContextMenu) -> 直达剧集选集
            else if (key == LogicalKeyboardKey.contextMenu) {
              if (widget.episodes != null && widget.episodes!.isNotEmpty) {
                _openEpisodeDrawer();
              }
            }
            // 4. 快退 10 秒 (ArrowLeft / MediaRewind)
            else if (key == LogicalKeyboardKey.arrowLeft ||
                     key == LogicalKeyboardKey.mediaRewind) {
              if (_showControls) {
                // 🛡️ 控制栏处于展开状态时：方向键严格用于底栏按钮间导航，绝对禁止触发快退 10 秒
                return;
              }
              final target = _position - const Duration(seconds: 10);
              _userSeek(target < Duration.zero ? Duration.zero : target);
              _showOsd(text: '快退 10 秒', icon: Icons.fast_rewind);
              _startHideTimer();
            }
            // 5. 快进 10 秒 (ArrowRight / MediaFastForward)
            else if (key == LogicalKeyboardKey.arrowRight ||
                     key == LogicalKeyboardKey.mediaFastForward) {
              if (_showControls) {
                // 🛡️ 控制栏处于展开状态时：方向键严格用于底栏按钮间导航，绝对禁止触发快进 10 秒
                return;
              }
              final target = _position + const Duration(seconds: 10);
              _userSeek(target > _duration ? _duration : target);
              _showOsd(text: '快进 10 秒', icon: Icons.fast_forward);
              _startHideTimer();
            }
            // 6. 上一集 / 下一集 (Bracket / MediaTrack)
            else if ((key == LogicalKeyboardKey.bracketLeft || key == LogicalKeyboardKey.mediaTrackPrevious) && _currentEpIndex > 0) {
              _switchEpisode(_currentEpIndex - 1);
            } else if ((key == LogicalKeyboardKey.bracketRight || key == LogicalKeyboardKey.mediaTrackNext) &&
                widget.episodes != null &&
                _currentEpIndex + 1 < widget.episodes!.length) {
              _switchEpisode(_currentEpIndex + 1);
            }
            // 7. 向上键 (ArrowUp)：遥控器空间寻焦与音量控制
            else if (key == LogicalKeyboardKey.arrowUp) {
              if (_showControls) {
                // 🛡️ 控制栏处于展开状态时：向上键严格用于空间寻焦向顶部栏移动！
                // 只有当焦点已经在顶部栏任意按钮上时，用户再次按向上键才退出控制栏回归观影态。
                final isAlreadyOnTopBar = _topBackFocusNode.hasFocus ||
                    _topPipFocusNode.hasFocus ||
                    _topCastFocusNode.hasFocus ||
                    _danmakuFocusNode.hasFocus ||
                    _fitFocusNode.hasFocus ||
                    _moreSettingsFocusNode.hasFocus;

                if (isAlreadyOnTopBar) {
                  // 已经在顶部栏按向上键：拦截保持，绝不误关控制栏
                  _startHideTimer(const Duration(seconds: 8));
                } else if (_progressBarFocusNode.hasFocus) {
                  // 焦点在进度条上：向上键使焦点平滑升入头顶顶部栏
                  final percent = (_duration.inMilliseconds > 0)
                      ? (_position.inMilliseconds / _duration.inMilliseconds)
                      : 0.0;
                  if (percent < 0.5) {
                    // 播放进度在前 50%（屏幕左侧）：向上直接聚焦左上角返回按钮！
                    _topBackFocusNode.requestFocus();
                  } else if (_topPipFocusNode.canRequestFocus) {
                    _topPipFocusNode.requestFocus();
                  } else if (_topCastFocusNode.canRequestFocus) {
                    _topCastFocusNode.requestFocus();
                  } else if (_danmakuFocusNode.canRequestFocus) {
                    _danmakuFocusNode.requestFocus();
                  } else {
                    _topBackFocusNode.requestFocus();
                  }
                  _startHideTimer(const Duration(seconds: 8));
                } else {
                  // 焦点在底栏：向上键进入进度条
                  _progressBarFocusNode.requestFocus();
                  _startHideTimer(const Duration(seconds: 8));
                }
                return;
              }
              final newVol = (_volume + 10.0).clamp(0.0, 100.0);
              setState(() => _volume = newVol);
              _player.setVolume(newVol);
              _showOsd(text: '音量 ${newVol.toInt()}%', icon: Icons.volume_up);
              _startHideTimer();
            }
            // 8. 向下键 (ArrowDown)：呼出控制栏或向下寻焦
            else if (key == LogicalKeyboardKey.arrowDown) {
              if (!_showControls) {
                // TV 端经典交互：播放中按向下键呼出控制栏并聚焦底栏
                _focusControls(defaultNode: _playPauseFocusNode);
                return;
              }
              // 控制栏已展开状态下：
              if (_topBackFocusNode.hasFocus ||
                  _topPipFocusNode.hasFocus ||
                  _topCastFocusNode.hasFocus ||
                  _danmakuFocusNode.hasFocus ||
                  _fitFocusNode.hasFocus ||
                  _moreSettingsFocusNode.hasFocus) {
                // 焦点在顶部栏：向下键回落到播放进度条
                _progressBarFocusNode.requestFocus();
                _startHideTimer(const Duration(seconds: 8));
              } else if (_progressBarFocusNode.hasFocus) {
                // 焦点在进度条：向下键回落到底栏播放暂停按钮
                _playPauseFocusNode.requestFocus();
                _startHideTimer(const Duration(seconds: 8));
              } else {
                _playPauseFocusNode.requestFocus();
                _startHideTimer(const Duration(seconds: 8));
              }
            }
            // 9. 静音 / 弹幕 / 全屏
            else if (key == LogicalKeyboardKey.keyM) {
              _toggleMute();
            } else if (key == LogicalKeyboardKey.keyD) {
              setState(() => _danmakuEnabled = !_danmakuEnabled);
              _showOsd(
                text: _danmakuEnabled ? '弹幕已开启' : '弹幕已关闭',
                icon: _danmakuEnabled ? Icons.comment : Icons.comments_disabled,
              );
            } else if (key == LogicalKeyboardKey.keyF || key == LogicalKeyboardKey.f11) {
              _setFullscreen(!_isFullscreen);
            }
            // 10. 返回键分级防护 (Escape / GoBack)
            else if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
              final canExit = _handleBackAction();
              if (canExit) {
                Navigator.maybePop(context);
              }
            }
          },
        child: MouseRegion(
          onHover: (event) {
            // 🛡️ 核心守卫：仅真实鼠标移动响应 Hover 唤醒控制栏；
            // 严禁触摸触控屏触发 Hover，彻底杜绝手机轻点时控制栏“刚显示即被 onTap 瞬关”的双重判定缺陷！
            if (event.kind != PointerDeviceKind.mouse) return;
            if (_isLocked || _showEpisodeDrawer) return;
            if (!_showControls) {
              setState(() => _showControls = true);
            }
            _startHideTimer();
          },
          child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          key: const ValueKey('hiker-video-surface'),
          onTap: _toggleControls,
          onDoubleTapDown: (d) => _doubleTapDetails = d,
          onDoubleTap: () => _handleDoubleTap(screenWidth),
          onLongPressStart: _handleLongPressStart,
          onLongPressEnd: _handleLongPressEnd,
          onLongPressCancel: _handleLongPressCancel,
          onVerticalDragStart: (d) => _handleVerticalDragStart(d, screenWidth),
          onVerticalDragUpdate: (d) => _handleVerticalDragUpdate(d, screenHeight),
          onVerticalDragEnd: _handleDragEnd,
          onHorizontalDragStart: _handleHorizontalDragStart,
          onHorizontalDragUpdate: (d) => _handleHorizontalDragUpdate(d, screenWidth),
          onHorizontalDragEnd: _handleDragEnd,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 1. 核心视频渲染图层 (始终挂载 Video 渲染控件以准备原生纹理，禁用 media_kit 默认红条控件)
              Center(
                child: Video(
                  controller: _controller,
                  fit: _fitMode,
                  controls: NoVideoControls,
                ),
              ),

              // 1.5 全链路起播首帧与断点对齐加载遮罩 (平滑淡出，彻底消除底层原生纹理初期的黑屏与跳变)
              IgnorePointer(
                ignoring: _hasRenderedFirstFrame,
                child: AnimatedOpacity(
                  opacity: _hasRenderedFirstFrame ? 0.0 : 1.0,
                  duration: const Duration(milliseconds: 280),
                  curve: Curves.easeOut,
                  child: _buildLoadingStage(),
                ),
              ),

              // 2. 弹幕悬浮轨道图层 (60fps 轨道式渲染)
              DanmakuView(
                danmakuList: _danmakuList,
                currentPosition: _position,
                enabled: _danmakuEnabled,
                opacity: _danmakuOpacity,
                fontSize: _danmakuFontSize,
              ),

              // 3. 屏幕亮度遮罩 (Android 平台已直接通过硬件窗口调节屏幕背光，非 Android 平台通过黑色半透明滤镜兜底)
              IgnorePointer(
                child: Container(
                  color: (!kIsWeb && Platform.isAndroid)
                      ? Colors.transparent
                      : Colors.black.withOpacity((1.0 - _brightness) * 0.75),
                ),
              ),

              // 3.5 缓冲中提示指示器 (仅在首帧渲染后中途缓冲时展示，不与前置全屏加载动画重叠)
              if (_isInitialized && _isBuffering && _playbackError == null && _hasRenderedFirstFrame)
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                        ),
                        SizedBox(width: 10),
                        Text('正在缓冲...', style: TextStyle(color: Colors.white, fontSize: 13)),
                      ],
                    ),
                  ),
                ),

              // 3.6 播放异常兜底与一键重试卡片
              if (_playbackError != null)
                Center(
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 360),
                    margin: const EdgeInsets.symmetric(horizontal: 24),
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.85),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.white24),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline_rounded, color: Colors.orangeAccent, size: 36),
                        const SizedBox(height: 10),
                        const Text(
                          '视频加载受阻',
                          style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _playbackError!,
                          style: const TextStyle(color: Colors.white70, fontSize: 12),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            FilledButton.icon(
                              onPressed: _retryCurrentEpisode,
                              icon: const Icon(Icons.refresh, size: 16),
                              label: const Text('重试加载'),
                            ),
                            if (_m3u8Tracks.length > 1)
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white),
                                onPressed: () {
                                  final currentIdx = _currentTrack != null
                                      ? _m3u8Tracks.indexOf(_currentTrack!)
                                      : -1;
                                  final nextIdx =
                                      (currentIdx + 1) % _m3u8Tracks.length;
                                  if (_episodeRequest != null) {
                                    _openAlternateTrack(_m3u8Tracks[nextIdx],
                                        _episodeRequest!);
                                  }
                                },
                                icon: const Icon(Icons.shuffle, size: 16),
                                label: const Text('换线路'),
                              ),
                            if (widget.episodes != null &&
                                widget.episodes!.length > 1)
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white),
                                onPressed: () =>
                                    setState(() => _showEpisodeDrawer = true),
                                icon: const Icon(Icons.format_list_bulleted,
                                    size: 16),
                                label: const Text('选集'),
                              ),
                            if (widget.episodes != null &&
                                _currentEpIndex + 1 < widget.episodes!.length)
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white),
                                onPressed: () =>
                                    _switchEpisode(_currentEpIndex + 1),
                                icon: const Icon(Icons.skip_next, size: 16),
                                label: const Text('下一集'),
                              ),
                            TextButton(
                              style: TextButton.styleFrom(
                                  foregroundColor: Colors.white70),
                              onPressed: () => Navigator.maybePop(context),
                              child: const Text('返回'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),

              // 4. 屏幕中心动态提示气泡
              if (_osdPrompt != null)
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.85),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.white24),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_osdIcon != null) ...[
                          Icon(_osdIcon, color: Colors.white, size: 26),
                          const SizedBox(width: 10),
                        ],
                        Text(
                          _osdPrompt!,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: isTv ? 22 : 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // 5. 屏幕锁定控制按钮
              if (_showControls && !_inSystemPip)
                Positioned(
                  left: 20,
                  top: screenHeight / 2 - 24,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {},
                    child: IconButton(
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black54,
                        padding: const EdgeInsets.all(12),
                      ),
                      icon: Icon(
                        _isLocked ? Icons.lock : Icons.lock_open,
                        color: _isLocked ? Colors.orange : Colors.white,
                        size: 24,
                      ),
                      onPressed: () {
                        setState(() => _isLocked = !_isLocked);
                        _showOsd(
                          text: _isLocked ? '屏幕已锁定' : '屏幕已解锁',
                          icon: _isLocked ? Icons.lock : Icons.lock_open,
                        );
                        _startHideTimer();
                      },
                    ),
                  ),
                ),

              // 6. 顶部渐变标题栏与工具条
              if (_showControls && !_isLocked && !_inSystemPip)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: (_) => _hideControlsTimer?.cancel(),
                    onPointerUp: (_) => _startHideTimer(),
                    onPointerCancel: (_) => _startHideTimer(),
                    child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: isSmallScreen ? 12 : 16,
                      vertical: isSmallScreen ? 8 : 12,
                    ),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Colors.black87, Colors.transparent],
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                      ),
                    ),
                    child: SafeArea(
                      child: Row(
                        children: [
                          TvFocusable(
                            focusNode: _topBackFocusNode,
                            onCustomKeyEvent: _handleTopBarKeyEvent,
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => Navigator.of(context).pop(),
                            child: const Padding(
                              padding: EdgeInsets.all(6),
                              child: Icon(Icons.arrow_back, color: Colors.white, size: 22),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  widget.title,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: isSmallScreen ? 15 : 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (widget.episodes != null && _currentEpIndex < widget.episodes!.length)
                                  Text(
                                    _cleanEpTitle(widget.episodes![_currentEpIndex], _currentEpIndex),
                                    style: TextStyle(
                                      color: Colors.white70,
                                      fontSize: isSmallScreen ? 10.5 : 11,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                              ],
                            ),
                          ),
                          if (isSmallScreen) ...[
                            // 小屏幕/竖屏：小窗、DLNA投屏、弹幕开关与播放设置更多菜单
                            TvFocusable(
                              focusNode: _topPipFocusNode,
                              onCustomKeyEvent: _handleTopBarKeyEvent,
                              borderRadius: BorderRadius.circular(8),
                              onTap: _enterInAppMiniWindow,
                              child: const Padding(
                                padding: EdgeInsets.all(6),
                                child: Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white, size: 20),
                              ),
                            ),
                            const SizedBox(width: 4),
                            TvFocusable(
                              focusNode: _topCastFocusNode,
                              onCustomKeyEvent: _handleTopBarKeyEvent,
                              borderRadius: BorderRadius.circular(8),
                              onTap: () {
                                CastControlSheet.show(
                                  context,
                                  videoUrl: _resolvedPlayUrl ?? _currentTrack?.url ?? widget.videoUrl,
                                  title: widget.title,
                                  onCastStarted: () {
                                    _player.pause();
                                  },
                                );
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    const Icon(Icons.cast, color: Colors.white, size: 20),
                                    if (DlnaService.instance.isCasting)
                                      Positioned(
                                        top: -2,
                                        right: -2,
                                        child: Container(
                                          width: 7,
                                          height: 7,
                                          decoration: const BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: Colors.greenAccent,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            TvFocusable(
                              focusNode: _danmakuFocusNode,
                              onCustomKeyEvent: _handleTopBarKeyEvent,
                              borderRadius: BorderRadius.circular(8),
                              onTap: () {
                                setState(() => _danmakuEnabled = !_danmakuEnabled);
                                _showOsd(
                                  text: _danmakuEnabled ? '弹幕已开启' : '弹幕已关闭',
                                  icon: _danmakuEnabled ? Icons.comment : Icons.comments_disabled,
                                );
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Icon(
                                  _danmakuEnabled ? Icons.comment : Icons.comments_disabled_outlined,
                                  color: _danmakuEnabled ? Colors.white : Colors.white54,
                                  size: 20,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            TvFocusable(
                              focusNode: _fitFocusNode,
                              onCustomKeyEvent: _handleTopBarKeyEvent,
                              borderRadius: BorderRadius.circular(8),
                              onTap: _cycleFitMode,
                              child: const Padding(
                                padding: EdgeInsets.all(6),
                                child: Icon(Icons.aspect_ratio, color: Colors.white, size: 20),
                              ),
                            ),
                            const SizedBox(width: 4),
                            TvFocusable(
                              focusNode: _moreSettingsFocusNode,
                              onCustomKeyEvent: _handleTopBarKeyEvent,
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => _showPlayerMoreSettingsSheet(context),
                              child: const Padding(
                                padding: EdgeInsets.all(6),
                                child: Icon(Icons.more_horiz_rounded, color: Colors.white, size: 20),
                              ),
                            ),
                          ] else ...[
                            // 大屏幕/宽屏全屏：头顶工具栏全面接入 TvFocusable 遥控器双向空间寻焦
                            TvFocusable(
                              focusNode: _topPipFocusNode,
                              onCustomKeyEvent: _handleTopBarKeyEvent,
                              borderRadius: BorderRadius.circular(8),
                              onTap: _enterInAppMiniWindow,
                              child: const Padding(
                                padding: EdgeInsets.all(6),
                                child: Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white, size: 20),
                              ),
                            ),
                            if (_systemPipSupported) ...[
                              const SizedBox(width: 4),
                              IconButton(
                                icon: const Icon(Icons.picture_in_picture_rounded, color: Colors.white, size: 20),
                                tooltip: '系统画中画 (切出桌面)',
                                onPressed: () => VideoPipManager.instance.enterSystemPip(),
                              ),
                            ],
                            const SizedBox(width: 4),
                            // DLNA 大屏投屏
                            TvFocusable(
                              focusNode: _topCastFocusNode,
                              onCustomKeyEvent: _handleTopBarKeyEvent,
                              borderRadius: BorderRadius.circular(8),
                              onTap: () {
                                CastControlSheet.show(
                                  context,
                                  videoUrl: _resolvedPlayUrl ?? _currentTrack?.url ?? widget.videoUrl,
                                  title: widget.title,
                                  onCastStarted: () {
                                    _player.pause();
                                  },
                                );
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    const Icon(Icons.cast, color: Colors.white, size: 20),
                                    if (DlnaService.instance.isCasting)
                                      Positioned(
                                        top: -2,
                                        right: -2,
                                        child: Container(
                                          width: 8,
                                          height: 8,
                                          decoration: const BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: Colors.greenAccent,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            // 弹幕开关 (头顶)
                            TvFocusable(
                              focusNode: _danmakuFocusNode,
                              onCustomKeyEvent: _handleTopBarKeyEvent,
                              borderRadius: BorderRadius.circular(8),
                              onTap: () {
                                setState(() => _danmakuEnabled = !_danmakuEnabled);
                                _showOsd(
                                  text: _danmakuEnabled ? '弹幕已开启' : '弹幕已关闭',
                                  icon: _danmakuEnabled ? Icons.comment : Icons.comments_disabled,
                                );
                                _startHideTimer();
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Icon(
                                  _danmakuEnabled ? Icons.comment : Icons.comments_disabled_outlined,
                                  color: _danmakuEnabled ? Colors.white : Colors.white54,
                                  size: 20,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            // 画面比例 (头顶)
                            TvFocusable(
                              focusNode: _fitFocusNode,
                              onCustomKeyEvent: _handleTopBarKeyEvent,
                              borderRadius: BorderRadius.circular(8),
                              onTap: _cycleFitMode,
                              child: const Padding(
                                padding: EdgeInsets.all(6),
                                child: Icon(Icons.aspect_ratio, color: Colors.white, size: 20),
                              ),
                            ),
                            const SizedBox(width: 4),
                            // 更多播放设置 (头顶)
                            TvFocusable(
                              focusNode: _moreSettingsFocusNode,
                              onCustomKeyEvent: _handleTopBarKeyEvent,
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => _showPlayerMoreSettingsSheet(context),
                              child: const Padding(
                                padding: EdgeInsets.all(6),
                                child: Icon(Icons.more_horiz_rounded, color: Colors.white, size: 20),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // 7. 底部控制栏与选集
              if (_showControls && !_isLocked && _isInitialized && !_inSystemPip)
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: (_) => _hideControlsTimer?.cancel(),
                    onPointerUp: (_) => _startHideTimer(),
                    onPointerCancel: (_) => _startHideTimer(),
                    child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: isSmallScreen ? 14 : 24,
                      vertical: isSmallScreen ? 8 : 12,
                    ),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Colors.transparent, Colors.black87],
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                      ),
                    ),
                    child: SafeArea(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TvFocusable(
                            focusNode: _progressBarFocusNode,
                            onCustomKeyEvent: _handleProgressBarKeyEvent,
                            borderRadius: BorderRadius.circular(10),
                            scaleMultiplier: 1.0,
                            showFocusBorder: false,
                            showFocusShadow: false,
                            onTap: () {
                              _player.playOrPause();
                              _startHideTimer();
                            },
                            builder: (context, isFocused) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                child: Row(
                                  children: [
                                    Text(
                                      _formatDuration(_isResumePending && _pendingResumePosition != null
                                          ? _pendingResumePosition!
                                          : _position),
                                      style: TextStyle(
                                        color: Colors.white70,
                                        fontSize: isSmallScreen ? 11.5 : 13,
                                      ),
                                    ),
                                    Expanded(
                                      child: Stack(
                                        alignment: Alignment.center,
                                        children: [
                                          if (_danmakuList.isNotEmpty && _duration.inSeconds > 0)
                                            Padding(
                                              padding: const EdgeInsets.symmetric(horizontal: 14),
                                              child: DanmakuHeatmap(
                                                danmakuList: _danmakuList,
                                                duration: _duration,
                                                height: isSmallScreen ? 18 : 22,
                                                waveColor: Theme.of(context).colorScheme.primary.withOpacity(0.45),
                                              ),
                                            ),
                                          SliderTheme(
                                            data: SliderTheme.of(context).copyWith(
                                              trackHeight: isFocused ? 4.0 : 3.0,
                                              thumbShape: RoundSliderThumbShape(
                                                enabledThumbRadius: isFocused
                                                    ? (isSmallScreen ? 7.5 : 9.0)
                                                    : (isSmallScreen ? 4.5 : 5.5),
                                                elevation: isFocused ? 3.0 : 0.0,
                                                pressedElevation: isFocused ? 5.0 : 2.0,
                                              ),
                                              overlayShape: RoundSliderOverlayShape(
                                                overlayRadius: isFocused ? 16 : 0,
                                              ),
                                              activeTrackColor: Theme.of(context).colorScheme.primary,
                                              secondaryActiveTrackColor: Colors.white54,
                                              inactiveTrackColor: Colors.white24,
                                              thumbColor: Colors.white,
                                              overlayColor: isFocused
                                                  ? Theme.of(context).colorScheme.primary.withOpacity(0.35)
                                                  : Colors.transparent,
                                            ),
                                            child: Slider(
                                              value: (_isResumePending && _pendingResumePosition != null
                                                      ? _pendingResumePosition!.inSeconds
                                                      : _position.inSeconds)
                                                  .clamp(0, _duration.inSeconds > 0 ? _duration.inSeconds : 1)
                                                  .toDouble(),
                                              secondaryTrackValue: _duration.inSeconds > 0
                                                  ? _bufferPosition.inSeconds.clamp(0, _duration.inSeconds).toDouble()
                                                  : 0.0,
                                              max: _duration.inSeconds > 0 ? _duration.inSeconds.toDouble() : 1.0,
                                              onChangeStart: (_) {
                                                _isUserSeeking = true;
                                                _hideControlsTimer?.cancel();
                                              },
                                              onChangeEnd: (_) {
                                                _startHideTimer();
                                                Future.delayed(const Duration(milliseconds: 1200), () {
                                                  if (mounted) _isUserSeeking = false;
                                                });
                                              },
                                              onChanged: (val) {
                                                _userSeek(Duration(seconds: val.toInt()));
                                              },
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Text(
                                      _formatDuration(_duration),
                                      style: TextStyle(
                                        color: isFocused ? Colors.white : Colors.white70,
                                        fontWeight: isFocused ? FontWeight.bold : FontWeight.normal,
                                        fontSize: isSmallScreen ? 11.5 : 13,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                          if (isSmallScreen) ...[
                            // 小屏幕/竖屏自适应控制行 (避免 Expanded 僵硬挤压导致 RenderFlex 溢出)
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (widget.episodes != null && widget.episodes!.length > 1)
                                      IconButton(
                                        icon: Icon(
                                          Icons.skip_previous_rounded,
                                          color: _currentEpIndex > 0 ? Colors.white : Colors.white30,
                                          size: 26,
                                        ),
                                        padding: const EdgeInsets.all(4),
                                        constraints: const BoxConstraints(),
                                        tooltip: '上一集',
                                        onPressed: _currentEpIndex > 0
                                            ? () => _switchEpisode(_currentEpIndex - 1)
                                            : null,
                                      ),
                                    if (screenWidth >= 380) ...[
                                      const SizedBox(width: 8),
                                      IconButton(
                                        icon: const Icon(Icons.replay_10, color: Colors.white, size: 24),
                                        padding: const EdgeInsets.all(4),
                                        constraints: const BoxConstraints(),
                                        tooltip: '快退 10 秒',
                                        onPressed: () {
                                          _userSeek(_position - const Duration(seconds: 10));
                                          _startHideTimer();
                                        },
                                      ),
                                    ],
                                    const SizedBox(width: 8),
                                    IconButton(
                                      icon: Icon(
                                        _isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled,
                                        color: Colors.white,
                                        size: 40,
                                      ),
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(),
                                      tooltip: _isPlaying ? '暂停' : '播放',
                                      onPressed: () {
                                        _player.playOrPause();
                                        _startHideTimer();
                                      },
                                    ),
                                    if (screenWidth >= 380) ...[
                                      const SizedBox(width: 8),
                                      IconButton(
                                        icon: const Icon(Icons.forward_10, color: Colors.white, size: 24),
                                        padding: const EdgeInsets.all(4),
                                        constraints: const BoxConstraints(),
                                        tooltip: '快进 10 秒',
                                        onPressed: () {
                                          _userSeek(_position + const Duration(seconds: 10));
                                          _startHideTimer();
                                        },
                                      ),
                                    ],
                                    if (widget.episodes != null && widget.episodes!.length > 1) ...[
                                      const SizedBox(width: 8),
                                      IconButton(
                                        icon: Icon(
                                          Icons.skip_next_rounded,
                                          color: _currentEpIndex + 1 < widget.episodes!.length
                                              ? Colors.white
                                              : Colors.white30,
                                          size: 26,
                                        ),
                                        padding: const EdgeInsets.all(4),
                                        constraints: const BoxConstraints(),
                                        tooltip: '下一集',
                                        onPressed: _currentEpIndex + 1 < widget.episodes!.length
                                            ? () => _switchEpisode(_currentEpIndex + 1)
                                            : null,
                                      ),
                                    ],
                                  ],
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (widget.episodes != null && widget.episodes!.isNotEmpty)
                                      if (screenWidth >= 480)
                                        TextButton.icon(
                                          style: TextButton.styleFrom(
                                            foregroundColor: Colors.white,
                                            backgroundColor: Colors.white24,
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                            visualDensity: VisualDensity.compact,
                                          ),
                                          icon: const Icon(Icons.list, size: 16),
                                          label: Text('选集 (${widget.episodes!.length})', style: const TextStyle(fontSize: 12)),
                                          onPressed: _openEpisodeDrawer,
                                        )
                                      else
                                        IconButton(
                                          icon: const Icon(Icons.format_list_bulleted_rounded, color: Colors.white, size: 24),
                                          padding: const EdgeInsets.all(4),
                                          constraints: const BoxConstraints(),
                                          tooltip: '选集 (${widget.episodes!.length})',
                                          onPressed: _openEpisodeDrawer,
                                        ),

                                    const SizedBox(width: 8),
                                    IconButton(
                                      icon: Icon(
                                        _isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                                        color: Colors.white,
                                        size: 26,
                                      ),
                                      padding: const EdgeInsets.all(4),
                                      constraints: const BoxConstraints(),
                                      tooltip: _isFullscreen ? '退出全屏' : '全屏播放',
                                      onPressed: () => _setFullscreen(!_isFullscreen),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ] else ...[
                            // 大屏幕/宽屏全屏/TV端：居中对称控制行 (全面接入 TvFocusable 遥控空间寻焦)
                            Row(
                              children: [
                                const Expanded(child: SizedBox.shrink()),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (widget.episodes != null && widget.episodes!.length > 1)
                                      TvFocusable(
                                        focusNode: _prevEpFocusNode,
                                        onCustomKeyEvent: _handleControlBarKeyEvent,
                                        borderRadius: BorderRadius.circular(20),
                                        onTap: _currentEpIndex > 0 ? () => _switchEpisode(_currentEpIndex - 1) : null,
                                        child: Padding(
                                          padding: const EdgeInsets.all(6),
                                          child: Icon(
                                            Icons.skip_previous_rounded,
                                            color: _currentEpIndex > 0 ? Colors.white : Colors.white30,
                                            size: 28,
                                          ),
                                        ),
                                      ),
                                    const SizedBox(width: 4),
                                    TvFocusable(
                                      focusNode: _rewindFocusNode,
                                      onCustomKeyEvent: _handleControlBarKeyEvent,
                                      borderRadius: BorderRadius.circular(20),
                                      onTap: () {
                                        _userSeek(_position - const Duration(seconds: 10));
                                        _startHideTimer();
                                      },
                                      child: const Padding(
                                        padding: EdgeInsets.all(6),
                                        child: Icon(Icons.replay_10, color: Colors.white, size: 26),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    TvFocusable(
                                      focusNode: _playPauseFocusNode,
                                      onCustomKeyEvent: _handleControlBarKeyEvent,
                                      borderRadius: BorderRadius.circular(24),
                                      onTap: () {
                                        _player.playOrPause();
                                        _startHideTimer();
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.all(4),
                                        child: Icon(
                                          _isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled,
                                          color: Colors.white,
                                          size: 42,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    TvFocusable(
                                      focusNode: _fastForwardFocusNode,
                                      onCustomKeyEvent: _handleControlBarKeyEvent,
                                      borderRadius: BorderRadius.circular(20),
                                      onTap: () {
                                        _userSeek(_position + const Duration(seconds: 10));
                                        _startHideTimer();
                                      },
                                      child: const Padding(
                                        padding: EdgeInsets.all(6),
                                        child: Icon(Icons.forward_10, color: Colors.white, size: 26),
                                      ),
                                    ),
                                    if (widget.episodes != null && widget.episodes!.length > 1) ...[
                                      const SizedBox(width: 4),
                                      TvFocusable(
                                        focusNode: _nextEpFocusNode,
                                        onCustomKeyEvent: _handleControlBarKeyEvent,
                                        borderRadius: BorderRadius.circular(20),
                                        onTap: _currentEpIndex + 1 < widget.episodes!.length ? () => _switchEpisode(_currentEpIndex + 1) : null,
                                        child: Padding(
                                          padding: const EdgeInsets.all(6),
                                          child: Icon(
                                            Icons.skip_next_rounded,
                                            color: _currentEpIndex + 1 < widget.episodes!.length ? Colors.white : Colors.white30,
                                            size: 28,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                Expanded(
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      reverse: true,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (widget.episodes != null && widget.episodes!.isNotEmpty) ...[
                                            TvFocusable(
                                              focusNode: _episodesFocusNode,
                                              onCustomKeyEvent: _handleControlBarKeyEvent,
                                              borderRadius: BorderRadius.circular(8),
                                              onTap: _openEpisodeDrawer,
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                decoration: BoxDecoration(
                                                  color: Colors.white24,
                                                  borderRadius: BorderRadius.circular(8),
                                                ),
                                                child: Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    const Icon(Icons.list, size: 16, color: Colors.white),
                                                    const SizedBox(width: 4),
                                                    Text('选集 (${widget.episodes!.length})', style: const TextStyle(color: Colors.white, fontSize: 12)),
                                                  ],
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                          ],
                                          TvFocusable(
                                            focusNode: _speedFocusNode,
                                            onCustomKeyEvent: _handleControlBarKeyEvent,
                                            borderRadius: BorderRadius.circular(8),
                                            onTap: _cyclePlaybackRate,
                                            onLongPress: () => _showPlayerMoreSettingsSheet(context),
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                              decoration: BoxDecoration(
                                                border: Border.all(color: Colors.white70),
                                                borderRadius: BorderRadius.circular(8),
                                              ),
                                              child: Text(
                                                '${_playbackRate}x',
                                                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                                              ),
                                            ),
                                          ),
                                          if (_m3u8Tracks.isNotEmpty) ...[
                                            const SizedBox(width: 8),
                                            TvFocusable(
                                              focusNode: _qualityFocusNode,
                                              onCustomKeyEvent: _handleControlBarKeyEvent,
                                              borderRadius: BorderRadius.circular(8),
                                              onTap: _cycleQualityTrack,
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                                decoration: BoxDecoration(
                                                  color: Colors.white24,
                                                  borderRadius: BorderRadius.circular(8),
                                                ),
                                                child: Text(
                                                  _currentTrack?.label ?? '画质',
                                                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                                                ),
                                              ),
                                            ),
                                          ],
                                          const SizedBox(width: 8),
                                          TvFocusable(
                                            focusNode: _moreSettingsFocusNode,
                                            onCustomKeyEvent: _handleControlBarKeyEvent,
                                            borderRadius: BorderRadius.circular(8),
                                            onTap: () => _showPlayerMoreSettingsSheet(context),
                                            child: const Padding(
                                              padding: EdgeInsets.all(6),
                                              child: Icon(Icons.more_horiz_rounded, color: Colors.white, size: 22),
                                            ),
                                          ),
                                          if (!isTv) ...[
                                            const SizedBox(width: 8),
                                            IconButton(
                                              icon: Icon(
                                                _isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                                                color: Colors.white,
                                                size: 24,
                                              ),
                                              tooltip: _isFullscreen ? '退出全屏 (F / Esc)' : '全屏播放 (F / F11)',
                                              onPressed: () => _setFullscreen(!_isFullscreen),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // 8. 剧集选集滑出面板 (支持正倒序、长剧集 50 集分段导航、当前集自动定位与富文本净化)
              if (_showEpisodeDrawer && widget.episodes != null)
                _buildEpisodeDrawer(screenWidth),

              // 8. 下一集无缝连播倒计时浮层 (发烧友追剧体验)
              if (_isInitialized &&
                  !_isLocked &&
                  !_dismissAutoNext &&
                  _duration.inSeconds > 30 &&
                  (_duration - _position).inSeconds <= 15 &&
                  (_duration - _position).inSeconds > 0 &&
                  widget.episodes != null &&
                  _currentEpIndex < widget.episodes!.length - 1)
                _buildAutoNextEpisodeOverlay(),
            ],
          ),
        ),
      ),
    ),
  ),
);
  }

  Widget _buildEpisodeDrawer(double screenWidth) {
    final allEps = widget.episodes!;
    final total = allEps.length;
    final rangeCount = total <= _episodePageSize ? 1 : ((total - 1) ~/ _episodePageSize) + 1;
    final safeRange = _episodeRangeIndex.clamp(0, rangeCount - 1);
    final startOffset = safeRange * _episodePageSize;
    final endOffset = (startOffset + _episodePageSize).clamp(0, total);
    final activeRange = _rangeIndexForEpisode(_currentEpIndex, total, _isEpisodesReversed);

    return Positioned(
      top: 0,
      bottom: 0,
      right: 0,
      width: screenWidth > 600 ? 380 : (screenWidth < 400 ? screenWidth * 0.9 : screenWidth * 0.82),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: Container(
        color: Colors.black.withOpacity(0.94),
        padding: const EdgeInsets.all(16),
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _isBatchDownloadMode ? '选择离线下载集数' : '剧集选集 (共 $total 集)',
                          style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _isBatchDownloadMode
                              ? '已选 ${_selectedDownloadIndices.length} / $total 集 · 离线脱机永不过期'
                              : '正在播放: ${_cleanEpTitle(allEps[_currentEpIndex], _currentEpIndex)}',
                          style: TextStyle(
                            color: _isBatchDownloadMode
                                ? Colors.amberAccent
                                : Theme.of(context).colorScheme.primary,
                            fontSize: 11.5,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (!_isBatchDownloadMode) ...[
                    if (rangeCount > 1 && safeRange != activeRange)
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: Theme.of(context).colorScheme.primary,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: () => setState(() => _episodeRangeIndex = activeRange),
                        child: const Text('定位当前', style: TextStyle(fontSize: 12)),
                      ),
                    IconButton(
                      icon: Icon(
                        _isEpisodesReversed ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
                        color: Colors.white70,
                        size: 19,
                      ),
                      tooltip: _isEpisodesReversed ? '切换为正序' : '切换为倒序',
                      onPressed: () {
                        setState(() {
                          _isEpisodesReversed = !_isEpisodesReversed;
                          _episodeRangeIndex = _rangeIndexForEpisode(_currentEpIndex, total, _isEpisodesReversed);
                        });
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.download_for_offline_rounded, color: Colors.white, size: 21),
                      tooltip: '批量选择离线下载',
                      onPressed: _enterBatchDownloadMode,
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white70),
                      onPressed: () => setState(() {
                        _showEpisodeDrawer = false;
                        _isBatchDownloadMode = false;
                      }),
                    ),
                  ] else ...[
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      onPressed: _toggleSelectAllDownloads,
                      child: Text(
                        _selectedDownloadIndices.length == total ? '取消全选' : '全选',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white70),
                      tooltip: '退出多选',
                      onPressed: () => setState(() => _isBatchDownloadMode = false),
                    ),
                  ],
                ],
              ),
              if (_isBatchDownloadMode) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.green.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.green.withOpacity(0.3)),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.auto_awesome, color: Colors.greenAccent, size: 14),
                      SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '离线脱机保存：下载后永久保存在本地，脱机无网随时观看，永不过期！',
                          style: TextStyle(color: Colors.greenAccent, fontSize: 10.5, height: 1.25),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              // 多线路切换栏（独立清晰视口，绝对不被挤压遮挡）
              Builder(builder: (ctx) {
                final curEp = allEps[_currentEpIndex];
                final rawBackups = curEp['backupSources'];
                List<Map<String, String>> lines = [];
                if (rawBackups != null && rawBackups.isNotEmpty) {
                  try {
                    final list = jsonDecode(rawBackups);
                    if (list is List) {
                      lines = [
                        {'name': '默认线路', 'url': curEp['primaryUrl'] ?? curEp['url'] ?? ''},
                        for (final b in list)
                          if (b is Map)
                            {'name': (b['name'] ?? b['title'] ?? '备用线路').toString(), 'url': (b['url'] ?? '').toString()}
                      ];
                    }
                  } catch (_) {}
                }
                if (lines.length <= 1) return const SizedBox.shrink();

                return Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 6),
                  child: SizedBox(
                    height: 36,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      itemCount: lines.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (ctx, lIdx) {
                        final line = lines[lIdx];
                        final isSelected = (_currentBackupIndex == 0 && lIdx == 0) || (_currentBackupIndex == lIdx);
                        return ChoiceChip(
                          avatar: Icon(Icons.bolt, size: 14, color: isSelected ? Colors.amberAccent : Colors.white54),
                          label: Text(line['name'] ?? '线路 ${lIdx + 1}', style: const TextStyle(fontSize: 12)),
                          selected: isSelected,
                          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                          labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                          onSelected: (_) {
                            final targetUrl = line['url'] ?? '';
                            if (targetUrl.isNotEmpty) {
                              setState(() => _currentBackupIndex = lIdx);
                              _showOsd(text: '已切换线路: ${line['name']}', icon: Icons.shuffle);
                              _initPlayer(targetUrl, inheritPosition: _position);
                            }
                          },
                        );
                      },
                    ),
                  ),
                );
              }),
              if (rangeCount > 1) ...[
                const SizedBox(height: 6),
                SizedBox(
                  height: 34,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (int rIdx = 0; rIdx < rangeCount; rIdx++) ...[
                          if (rIdx > 0) const SizedBox(width: 6),
                          Builder(builder: (ctx) {
                            final s = rIdx * _episodePageSize;
                            final e = (s + _episodePageSize).clamp(0, total);
                            final label = _isEpisodesReversed
                                ? '${total - s}-${total - e + 1}'
                                : '${s + 1}-$e';
                            final selected = rIdx == safeRange;
                            return TvFocusable(
                              onTap: () => setState(() => _episodeRangeIndex = rIdx),
                              borderRadius: BorderRadius.circular(16),
                              scaleMultiplier: 1.05,
                              child: ChoiceChip(
                                label: Text(label, style: const TextStyle(fontSize: 11)),
                                selected: selected,
                                visualDensity: VisualDensity.compact,
                                labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                                onSelected: (_) => setState(() => _episodeRangeIndex = rIdx),
                              ),
                            );
                          }),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
              const Divider(color: Colors.white24),
              Expanded(
                child: GridView.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: screenWidth < 450 ? 2 : 3,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: screenWidth < 450 ? 2.5 : 2.1,
                  ),
                  itemCount: endOffset - startOffset,
                  itemBuilder: (ctx, localIdx) {
                    final displayIdx = startOffset + localIdx;
                    final realIdx = _isEpisodesReversed ? (total - 1 - displayIdx) : displayIdx;
                    final ep = allEps[realIdx];
                    final title = _cleanEpTitle(ep, realIdx);
                    final rawTitle = ep['title'] ?? title;
                    final isPlaying = realIdx == _currentEpIndex;

                    if (_isBatchDownloadMode) {
                      final isSelected = _selectedDownloadIndices.contains(realIdx);
                      final status = _downloadStatusMap[rawTitle] ?? _downloadStatusMap[title];
                      final isDownloaded = status == 'completed';
                      final isDownloading = status == 'downloading' || status == 'pending';

                      return TvFocusable(
                        onTap: () => _toggleDownloadItem(realIdx),
                        child: Container(
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? Theme.of(context).colorScheme.primary.withOpacity(0.2)
                                : (isDownloaded
                                    ? Colors.green.withOpacity(0.12)
                                    : (isDownloading
                                        ? Colors.orange.withOpacity(0.12)
                                        : Colors.white12)),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isSelected
                                  ? Theme.of(context).colorScheme.primary
                                  : (isDownloaded
                                      ? Colors.green.withOpacity(0.4)
                                      : (isDownloading
                                          ? Colors.orange.withOpacity(0.4)
                                          : Colors.transparent)),
                              width: 1.2,
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 16,
                                height: 16,
                                margin: const EdgeInsets.only(right: 6),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? Theme.of(context).colorScheme.primary
                                      : Colors.transparent,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: isSelected
                                        ? Theme.of(context).colorScheme.primary
                                        : (isDownloaded
                                            ? Colors.green
                                            : Colors.white38),
                                    width: 1.2,
                                  ),
                                ),
                                child: isSelected
                                    ? const Icon(Icons.check, size: 11, color: Colors.white)
                                    : (isDownloaded
                                        ? const Icon(Icons.done_all, size: 10, color: Colors.green)
                                        : null),
                              ),
                              Expanded(
                                child: Text(
                                  title,
                                  style: TextStyle(
                                    color: isSelected
                                        ? Colors.white
                                        : (isDownloaded
                                            ? Colors.green
                                            : (isDownloading
                                                ? Colors.orange
                                                : Colors.white70)),
                                    fontWeight: isSelected || isPlaying
                                        ? FontWeight.bold
                                        : FontWeight.normal,
                                    fontSize: 11.5,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (isDownloaded || isDownloading)
                                Text(
                                  isDownloaded ? '已存' : '缓存中',
                                  style: TextStyle(
                                    fontSize: 9,
                                    color: isDownloaded ? Colors.green : Colors.orange,
                                  ),
                                )
                              else if (isPlaying)
                                Text(
                                  '正播',
                                  style: TextStyle(
                                    fontSize: 9,
                                    color: Theme.of(context).colorScheme.primary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    } else {
                      final isSelected = realIdx == _currentEpIndex;
                      return TvFocusable(
                        onTap: () => _switchEpisode(realIdx),
                        child: Container(
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? Theme.of(context).colorScheme.primary
                                : Colors.white12,
                            borderRadius: BorderRadius.circular(8),
                            border: isSelected
                                ? Border.all(color: Colors.white54, width: 1)
                                : null,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isSelected) ...[
                                const Icon(Icons.equalizer_rounded, color: Colors.white, size: 13),
                                const SizedBox(width: 3),
                              ],
                              Flexible(
                                child: Text(
                                  title,
                                  style: TextStyle(
                                    color: isSelected ? Colors.white : Colors.white70,
                                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                                    fontSize: 12,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                  },
                ),
              ),
              if (_isBatchDownloadMode) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.06),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '已选 ${_selectedDownloadIndices.length} / $total 集',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white70,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                        ),
                        icon: const Icon(Icons.folder_open_rounded, size: 15),
                        label: const Text('下载列表', style: TextStyle(fontSize: 11)),
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const DownloadsPage()),
                          );
                        },
                      ),
                      const SizedBox(width: 6),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        ),
                        onPressed: (_selectedDownloadIndices.isEmpty || _isEnqueueingBatch)
                            ? null
                            : _startBatchDownload,
                        icon: _isEnqueueingBatch
                            ? const SizedBox(
                                width: 12,
                                height: 12,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.download_rounded, size: 15),
                        label: Text(
                          _isEnqueueingBatch
                              ? '加入中...'
                              : '开始下载 (${_selectedDownloadIndices.length})',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildAutoNextEpisodeOverlay() {
    final nextIdx = _currentEpIndex + 1;
    final nextEp = widget.episodes![nextIdx];
    final nextTitle = _cleanEpTitle(nextEp, nextIdx);
    final remainingSecs = (_duration - _position).inSeconds;

    // 当倒计时归零时无缝切换下一集
    if (remainingSecs <= 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_dismissAutoNext) {
          _switchEpisode(nextIdx);
        }
      });
    }

    return Positioned(
      bottom: _showControls ? 96 : 32,
      right: 24,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: Material(
        color: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.black.withOpacity(0.85),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: Theme.of(context).colorScheme.primary.withOpacity(0.6),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.4),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.play_circle_fill_rounded,
                color: Theme.of(context).colorScheme.primary,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                '$remainingSecs秒后自动连播: $nextTitle',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 10),
              TvFocusable(
                onTap: () => _switchEpisode(nextIdx),
                child: FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  ),
                  onPressed: () => _switchEpisode(nextIdx),
                  child: const Text('立即播放', style: TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 16, color: Colors.white70),
                visualDensity: VisualDensity.compact,
                tooltip: '取消自动连播',
                onPressed: () {
                  setState(() => _dismissAutoNext = true);
                },
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}
