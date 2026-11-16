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
import '../../core/player/dlna_service.dart';
import '../../core/player/video_pip_manager.dart';
import '../components/tv_focusable_card.dart';
import '../components/danmaku_view.dart';
import '../components/danmaku_heatmap.dart';
import '../components/cast_control_sheet.dart';
import '../components/hiker_rich_text.dart';
import '../../core/player/hiker_media_action.dart';
import '../../core/router/hiker_action_parser.dart';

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
  double _volume = 80.0; // 0 ~ 100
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
      setState(
          () => _inSystemPip = VideoPipManager.instance.isInSystemPip.value);
    }
  }

  /// 校验流媒体元数据是否真正加载就绪，并精准完成断点对齐与解除保护锁 (规范 6.3)
  void _checkAndApplyResumeIfReady() {
    if (!_isResumePending || _hasAppliedResume) return;
    final target = _pendingResumePosition;
    if (target == null || target.inSeconds <= 3) {
      _isResumePending = false;
      _hasAppliedResume = true;
      return;
    }

    // 视频尚未加载出有效元数据 (duration 仍为 0)，继续等待，绝不在未加载前盲目提前 seek
    if (_duration <= Duration.zero) return;

    // 视频已加载出有效元数据！
    // 1. 若视频总时长小于断点目标 (例如视频只有 60 秒，但断点记录为 200 秒，说明视频源变更或花絮)，解除锁定
    if (_duration.inSeconds <= target.inSeconds) {
      _isResumePending = false;
      _hasAppliedResume = true;
      return;
    }

    // 2. 检查底层 media_kit 的 start 属性是否已经成功定位生效
    // 若当前播放位置已经处于目标断点附近 (允许 3 秒内的关键帧对齐误差)
    final diff = (_position.inSeconds - target.inSeconds).abs();
    if (diff <= 3) {
      _isResumePending = false;
      _hasAppliedResume = true;
      if (mounted) {
        _showOsd(
          text: '已自动恢复到上次播放位置 ${_formatDuration(target)}',
          icon: Icons.history_rounded,
        );
      }
      return;
    }

    // 3. 若底层原生 start 属性未被当前视频协议响应 (例如某些特定 HLS 流依然从 0 开始播)
    // 此时视频元数据已完全加载就绪 (duration > 0)，安全触发一次主动 seek 补偿对齐
    _hasAppliedResume = true;
    _player.seek(target).then((_) {
      if (mounted) {
        _isResumePending = false;
        _showOsd(
          text: '已自动恢复到上次播放位置 ${_formatDuration(target)}',
          icon: Icons.history_rounded,
        );
      }
    }).catchError((e) {
      debugPrint('[PlayerPage] 就绪态断点跳转异常: $e');
      if (mounted) _isResumePending = false;
    });
  }

  void _attachPlayerListeners() {
    if (_listenersAttached) return;
    _listenersAttached = true;
    int lastSavedSec = 0;
    _subscriptions.add(
      _player.stream.position.listen((pos) {
        if (mounted) {
          setState(() => _position = pos);
          _checkAndApplyResumeIfReady();
          if (!_isResumePending &&
              (pos.inSeconds - lastSavedSec).abs() >= 5 &&
              _duration.inSeconds > 0) {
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
        if (completed && mounted && !_dismissAutoNext) {
          _handleAutoPlayNext();
        }
      }),
    );

    _subscriptions.add(
      _player.stream.error.listen((err) async {
        debugPrint('[PlayerPage] 播放流异常: $err');
        // 平滑阶梯退避 (300ms)，避免底层播放器短时间内高频向 CDN 发起并发冲撞触发 Anti-Burst 403 拦截
        await Future.delayed(const Duration(milliseconds: 300));

        // 1. 若当前播放源带有 lazyRule 或选集脚本，且尚未自愈重试过，优先重新解析刷新防盗链 Token (对齐海阔 Android 原生)
        if (!_hasRetriedLazyResolve) {
          final healed = await _trySelfHealWithFreshLazyUrl();
          if (healed) return;
        }

        final failed = !(await _tryFailoverToBackup());
        if (failed && mounted) {
          setState(() {
            _isBuffering = false;
            _isInitialized = true;
            _playbackError =
                _formatPlaybackError(err.toString(), _resolvedPlayUrl);
          });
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
        }
      }),
    );
  }

  Future<void> _initPlayer(String targetUrl) async {
    if (mounted) {
      setState(() {
        _playbackError = null;
        _isBuffering = true;
        _bufferPosition = Duration.zero;
      });
    }

    _attachPlayerListeners();

    // 1. 规范 6.3：自动探查 M3U8 Master 物理码率，最高画质置顶作为第一顺位
    String playUrl = targetUrl.trim();

    try {
      playUrl = await resolveHikerMediaAction(
            playUrl,
            ruleTitle: widget.ruleTitle,
            detailUrl: widget.detailUrl,
            position: _currentEpIndex,
          ) ??
          '';
    } catch (error) {
      debugPrint('[PlayerPage] lazyRule 解析异常: $error');
      playUrl = '';
    }
    if (!mounted) return;

    if (playUrl.startsWith('video://')) {
      playUrl = playUrl.substring('video://'.length);
    }
    if (playUrl.startsWith('hiker://video')) {
      final u = Uri.tryParse(
          playUrl.startsWith('http') ? playUrl : 'http://mock$playUrl');
      playUrl = u?.queryParameters['url'] ??
          playUrl.substring('hiker://video'.length);
    }

    // 解包海阔多线路 / 多画质 JSON 播放载荷 ({"urls":[...],"names":[...],"headers":[...]})
    _m3u8Tracks = [];
    _currentTrack = null;
    _currentHeaders = {};
    _failedTrackUrls.clear();
    final payloadEntries = HikerActionParser.parsePlaybackPayload(playUrl);
    if (payloadEntries.isNotEmpty) {
      _m3u8Tracks = payloadEntries.asMap().entries.map((entry) {
        final idx = entry.key;
        final p = entry.value;
        final mergedHeaders = <String, String>{...p.headers};
        if (!mergedHeaders.containsKey('User-Agent') &&
            !mergedHeaders.containsKey('user-agent')) {
          mergedHeaders['User-Agent'] = AppHttpClient.platformDefaultUa;
        }
        return M3u8Track(
          label: p.label,
          url: p.url,
          bandwidth: 0,
          isDefault: idx == 0,
          headers: mergedHeaders,
        );
      }).toList();
      _currentTrack = _m3u8Tracks.first;
      playUrl = _currentTrack!.url;
      _currentHeaders = Map<String, String>.from(_currentTrack!.headers);

      // 聚合秒播赛马机制：若存在多条候选线路，并发阶梯探测出首包响应最快的一条秒级起播
      if (_m3u8Tracks.length > 1) {
        final initialDefault = _m3u8Tracks.first;
        try {
          final fastest = await VideoFastLoaderService.instance
              .raceFastestTrack(_m3u8Tracks);
          _currentTrack = fastest;
          playUrl = fastest.url;
          _currentHeaders = Map<String, String>.from(fastest.headers);
          if (fastest != initialDefault && mounted) {
            _showOsd(
                text: '⚡ 秒播加速: 已直连最佳线路 [${fastest.label}]', icon: Icons.bolt);
          }
        } catch (_) {
          _currentTrack = initialDefault;
        }
      }
    }

    // 剥离海阔自定义请求头 (;{Referer@...&&Origin@...})，避免直接传给 media_kit 导致 404
    final extracted = HikerActionParser.extractUrlAndHeaders(
      playUrl,
      initialHeaders: _currentHeaders.isNotEmpty ? _currentHeaders : null,
    );
    String cleanUrl = extracted.url;
    _currentHeaders = Map<String, String>.from(extracted.headers);

    if (!_currentHeaders.keys.any((key) => key.toLowerCase() == 'user-agent')) {
      _currentHeaders['User-Agent'] = AppHttpClient.platformDefaultUa;
    }

    final bool isSensitiveAuth =
        VideoFastLoaderService.hasSensitiveAuthToken(cleanUrl);
    // 仅在非敏感短效 Token 且未解析出多画质时才进行前置探测，杜绝消耗一次性 auth_key 导致 403
    if (!isSensitiveAuth &&
        _m3u8Tracks.length <= 1 &&
        M3u8QualityService.instance.isM3u8(cleanUrl)) {
      final tracks = await M3u8QualityService.instance.fetchAndAnalyze(
        cleanUrl,
        headers: _currentHeaders,
      );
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
        _currentTrack = _m3u8Tracks.firstWhere((t) => t.isDefault,
            orElse: () => _m3u8Tracks.first);
        cleanUrl = _currentTrack!.url;
      }
    }

    // 本地 file:// 路径标准化，兼容 Windows/Android libmpv 直接打开
    String openTarget = cleanUrl.trim();
    final lowerTarget = openTarget.toLowerCase();
    final bool isWebpageUrl = lowerTarget.contains('.html') ||
        lowerTarget.contains('.htm') ||
        lowerTarget.contains('/qkwplay/') ||
        lowerTarget.contains('hiker://empty');

    if (openTarget.isEmpty ||
        openTarget.startsWith('{') ||
        openTarget.startsWith('[') ||
        isWebpageUrl ||
        (!openTarget.startsWith('http://') &&
            !openTarget.startsWith('https://') &&
            !openTarget.startsWith('file://'))) {
      debugPrint('[PlayerPage] 拦截无效或非流媒体网页地址，避免底层播放器崩溃: $openTarget');
      // 1. 若当前播放源带有选集脚本或 lazyRule，且尚未自愈重试过，优先重新解析一次 (注意：已确认为普通 HTML 网页或无效页面除外，绝不进行二次重复超时求值以防 UI 卡死)
      if (!_hasRetriedLazyResolve && !isWebpageUrl) {
        final healed = await _trySelfHealWithFreshLazyUrl();
        if (healed) return;
      }
      final failed = !(await _tryFailoverToBackup());
      if (failed && mounted) {
        setState(() {
          _isBuffering = false;
          _isInitialized = true;
          _playbackError = isWebpageUrl
              ? '当前线路该集源站暂无直链数据，建议返回详情页切换至其他线路（推荐【全看秒播源】、【超清源】等）。'
              : '未能解析出有效播放地址';
        });
      }
      return;
    }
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
      if (widget.initialPosition != null &&
          widget.initialPosition! > Duration.zero) {
        savedProgress = widget.initialPosition!.inSeconds;
      } else {
        final currentEpTitle =
            widget.episodes != null && _currentEpIndex < widget.episodes!.length
                ? widget.episodes![_currentEpIndex]['title']
                : null;
        savedProgress = await AppDatabase.instance.getPlaybackProgress(
          widget.videoUrl,
          detailUrl: widget.detailUrl,
          episodeTitle: currentEpTitle,
        );
      }
    } catch (e) {
      debugPrint('[PlayerPage] 查询历史播放进度异常: $e');
    }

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

    // 核心重构：将断点进度直接通过 Media(start: ...) 注入底层 mpv 引擎
    // 杜绝因视频未加载出元数据就盲目 seek 导致失败或 0 秒覆写历史 (规范 6.3)
    await _player.open(
      Media(
        openTarget,
        httpHeaders: _currentHeaders.isNotEmpty ? _currentHeaders : null,
        start: _pendingResumePosition,
      ),
    );
    await _player.setRate(_playbackRate);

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
    final epTitle =
        widget.episodes != null && _currentEpIndex < widget.episodes!.length
            ? widget.episodes![_currentEpIndex]['title'] ?? widget.title
            : widget.title;

    final danmakus = await DanmakuService.instance.fetchDanmaku(
      seriesTitle: widget.title,
      episodeTitle: epTitle,
    );

    if (mounted && danmakus.isNotEmpty) {
      setState(() => _danmakuList = danmakus);
      _showOsd(text: '已装载 ${danmakus.length} 条弹幕', icon: Icons.comment);
    }
  }

  void _switchTrack(M3u8Track track) async {
    if (_currentTrack?.url == track.url) return;
    final curPos = _position;

    setState(() {
      _currentTrack = track;
      if (curPos > Duration.zero) {
        _pendingResumePosition = curPos;
        _isResumePending = true;
        _hasAppliedResume = false;
      }
    });

    _showOsd(text: '切换至: ${track.label}', icon: Icons.high_quality);
    final mergedInitial = <String, String>{
      ..._currentHeaders,
      ...track.headers,
    };
    final extracted = HikerActionParser.extractUrlAndHeaders(
      track.url,
      initialHeaders: mergedInitial,
    );
    _currentHeaders = extracted.headers;
    _resolvedPlayUrl = extracted.url;
    // 触发前序分片多线程预热，建立 CDN Keep-Alive 连接加速起播
    if (extracted.url.startsWith('http://') ||
        extracted.url.startsWith('https://')) {
      if (extracted.url.contains('.m3u8') || extracted.url.contains('/hls/')) {
        unawaited(VideoFastLoaderService.instance.prewarmM3u8Segments(
          extracted.url,
          headers: _currentHeaders.isNotEmpty ? _currentHeaders : null,
        ));
      }
    }

    await configurePlayerDirectAndUa(
      _player,
      userAgent: _currentHeaders['User-Agent'] ?? _currentHeaders['user-agent'],
    );

    await _player.open(
      Media(
        extracted.url,
        httpHeaders: extracted.headers.isNotEmpty ? extracted.headers : null,
        start: curPos > Duration.zero ? curPos : null,
      ),
    );
    if (_duration > Duration.zero) {
      _checkAndApplyResumeIfReady();
    }
  }

  void _startHideTimer([Duration duration = const Duration(seconds: 8)]) {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(duration, () {
      if (mounted && _isPlaying && !_showEpisodeDrawer) {
        setState(() => _showControls = false);
      }
    });
  }

  void _toggleControls() {
    if (_isLocked) {
      setState(() => _showControls = !_showControls);
      return;
    }
    setState(() => _showControls = !_showControls);
    if (_showControls) {
      _startHideTimer();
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
    if (widget.episodes != null &&
        _currentEpIndex + 1 < widget.episodes!.length) {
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
    if (_position.inSeconds > 3 && widget.detailUrl != null) {
      final epTitle =
          widget.episodes != null && _currentEpIndex < widget.episodes!.length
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
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(20)),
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
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold),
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
                        Text('${_danmakuFontSize.toInt()}px',
                            style: const TextStyle(fontSize: 12)),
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
                        Text('${(_danmakuOpacity * 100).toInt()}%',
                            style: const TextStyle(fontSize: 12)),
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
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(20)),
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
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 14),

                      // 1. 画质清晰度选择 (多清晰度轨道)
                      if (_m3u8Tracks.isNotEmpty) ...[
                        Row(
                          children: [
                            const Text('清晰度',
                                style: TextStyle(
                                    fontSize: 13, fontWeight: FontWeight.w600)),
                            const Spacer(),
                            Text(
                              _currentTrack?.label ?? '默认',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: theme.colorScheme.primary),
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
                                  label: Text(t.label,
                                      style: const TextStyle(fontSize: 12)),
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
                          const Text('播放倍速',
                              style: TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600)),
                          const Spacer(),
                          Text(
                            '${_playbackRate}x',
                            style: TextStyle(
                                fontSize: 12, color: theme.colorScheme.primary),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children:
                              [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0].map((rate) {
                            final isCur = _playbackRate == rate;
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text('${rate}x',
                                    style: const TextStyle(fontSize: 12)),
                                selected: isCur,
                                onSelected: (_) {
                                  setState(() => _playbackRate = rate);
                                  _player.setRate(rate);
                                  _showOsd(
                                      text: '${rate}x 倍速', icon: Icons.speed);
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
                      const Text('画面比例',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: ChoiceChip(
                              label: const Center(
                                  child: Text('默认比例',
                                      style: TextStyle(fontSize: 12))),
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
                              label: const Center(
                                  child: Text('铺满裁剪',
                                      style: TextStyle(fontSize: 12))),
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
                              label: const Center(
                                  child: Text('强制拉伸',
                                      style: TextStyle(fontSize: 12))),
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
                            icon: const Icon(
                                Icons.picture_in_picture_alt_rounded,
                                size: 18),
                            label: const Text('应用内小窗'),
                          ),
                          if (_systemPipSupported)
                            TextButton.icon(
                              onPressed: () {
                                Navigator.pop(ctx);
                                VideoPipManager.instance.enterSystemPip();
                              },
                              icon: const Icon(Icons.picture_in_picture_rounded,
                                  size: 18),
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

  // --- 手势交互处理 ---

  void _handleVerticalDragStart(DragStartDetails details, double screenWidth) {
    if (_isLocked) return;
    _dragStartY = details.localPosition.dy;
    if (details.localPosition.dx < screenWidth / 2) {
      _dragMode = 'left'; // 左侧调亮度
    } else {
      _dragMode = 'right'; // 右侧调音量
    }
  }

  void _handleVerticalDragUpdate(
      DragUpdateDetails details, double screenHeight) {
    if (_isLocked || _dragMode == 'none') return;
    final deltaY = _dragStartY - details.localPosition.dy;
    final ratio = deltaY / (screenHeight * 0.7);

    if (_dragMode == 'left') {
      final newBrightness = (_brightness + ratio * 0.05).clamp(0.05, 1.0);
      setState(() => _brightness = newBrightness);
      _showOsd(
        text: '亮度 ${(newBrightness * 100).toInt()}%',
        icon: Icons.brightness_6,
      );
    } else if (_dragMode == 'right') {
      final newVol = (_volume + ratio * 5.0).clamp(0.0, 100.0);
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
    _seekTarget = _position;
  }

  void _handleHorizontalDragUpdate(
      DragUpdateDetails details, double screenWidth) {
    if (_isLocked || _dragMode != 'horizontal') return;
    final deltaX = details.localPosition.dx - _dragStartX;
    final secondsDelta = (deltaX / screenWidth * 90).toInt();
    final target = _position + Duration(seconds: secondsDelta);
    _seekTarget = target < Duration.zero
        ? Duration.zero
        : (target > _duration ? _duration : target);

    final sign = secondsDelta >= 0 ? '+' : '';
    _showOsd(
      text:
          '[$sign$secondsDelta秒] ${_formatDuration(_seekTarget)} / ${_formatDuration(_duration)}',
      icon: secondsDelta >= 0 ? Icons.fast_forward : Icons.fast_rewind,
    );
  }

  void _handleDragEnd(DragEndDetails details) {
    if (_dragMode == 'horizontal' && !_isLocked) {
      _isResumePending = false;
      _hasAppliedResume = true;
      _player.seek(_seekTarget);
    }
    _dragMode = 'none';
    _startHideTimer();
  }

  void _handleDoubleTap() {
    if (_isLocked) return;
    _player.playOrPause();
    _showOsd(
      text: _isPlaying ? '暂停' : '播放',
      icon: _isPlaying ? Icons.pause : Icons.play_arrow,
    );
  }

  void _handleLongPressStart(LongPressStartDetails details) {
    if (_isLocked) return;
    _isLongPressing2x = true;
    _player.setRate(2.0);
    _showOsd(text: '两倍速快进中', icon: Icons.speed);
  }

  void _handleLongPressEnd(LongPressEndDetails details) {
    if (_isLongPressing2x) {
      _isLongPressing2x = false;
      _player.setRate(_playbackRate);
      _showOsd(text: '恢复正常速度', icon: Icons.play_arrow);
    }
  }

  /// 遭遇播放流受阻 (如 403 / auth_key 过期) 时，自动重新求值 lazyRule 刷新凭据 (对齐海阔 Android 原生脱机自愈规范)
  Future<bool> _trySelfHealWithFreshLazyUrl() async {
    if (_hasRetriedLazyResolve || widget.ruleTitle == null) return false;
    _hasRetriedLazyResolve = true;

    String? originalTarget;
    if (widget.episodes != null &&
        _currentEpIndex >= 0 &&
        _currentEpIndex < widget.episodes!.length) {
      originalTarget = widget.episodes![_currentEpIndex]['url'];
    } else {
      originalTarget = widget.videoUrl;
    }

    if (originalTarget == null || originalTarget.isEmpty) return false;
    final scriptAction = HikerActionParser.parseScriptAction(originalTarget);
    if (scriptAction == null) return false;

    debugPrint('[PlayerPage] 触发短效凭据自动自愈刷新: ${widget.title}');
    if (mounted) {
      _showOsd(text: '⚡ 检测到播放受阻，正在自动刷新凭证...', icon: Icons.refresh_rounded);
    }

    try {
      if (widget.ruleTitle != null) {
        await AppDatabase.instance.clearVarsByPrefix('${widget.ruleTitle}@');
      }
      final resolved = await resolveHikerMediaAction(
        originalTarget,
        ruleTitle: widget.ruleTitle,
        detailUrl: widget.detailUrl,
        position: _currentEpIndex,
      );
      if (resolved != null && mounted) {
        _showOsd(text: '⚡ 凭据刷新就绪，正在恢复播放', icon: Icons.flash_on);
        await _initPlayer(resolved);
        return true;
      }
    } catch (e) {
      debugPrint('[PlayerPage] 凭据自动自愈异常: $e');
    }
    return false;
  }

  Future<bool> _tryFailoverToBackup() async {
    // 1. 若当前多画质/多线路列表仍有未尝试的清晰度轨道（如 蓝光(需登录) 受阻 -> 自动降级 高清 / 标清），优先平滑切换
    if (_m3u8Tracks.length > 1) {
      if (_currentTrack != null) {
        _failedTrackUrls.add(_currentTrack!.url);
      }
      final nextTrack = _m3u8Tracks.cast<M3u8Track?>().firstWhere(
            (t) => t != null && !_failedTrackUrls.contains(t.url),
            orElse: () => null,
          );
      if (nextTrack != null) {
        if (mounted) setState(() => _currentTrack = nextTrack);
        _showOsd(text: '⚡ 当前画质受阻，已切换至 ${nextTrack.label}', icon: Icons.shuffle);
        // 平滑阶梯退避 (350ms)，防止 CDN 边缘节点对多画质切换进行瞬时高频限流
        await Future.delayed(const Duration(milliseconds: 350));
        final merged = <String, String>{...nextTrack.headers};
        final extracted = HikerActionParser.extractUrlAndHeaders(nextTrack.url,
            initialHeaders: merged);
        _currentHeaders = Map<String, String>.from(extracted.headers);
        if (!_currentHeaders.containsKey('User-Agent') &&
            !_currentHeaders.containsKey('user-agent')) {
          _currentHeaders['User-Agent'] = AppHttpClient.platformDefaultUa;
        }
        _resolvedPlayUrl = extracted.url;
        final curPos = _position;
        if (curPos > Duration.zero) {
          _pendingResumePosition = curPos;
          _isResumePending = true;
          _hasAppliedResume = false;
        }
        await configurePlayerDirectAndUa(
          _player,
          userAgent:
              _currentHeaders['User-Agent'] ?? _currentHeaders['user-agent'],
        );
        await _player.open(
          Media(
            extracted.url,
            httpHeaders: _currentHeaders.isNotEmpty ? _currentHeaders : null,
            start: curPos > Duration.zero ? curPos : null,
          ),
        );
        if (_duration > Duration.zero) {
          _checkAndApplyResumeIfReady();
        }
        return true;
      }
    }

    if (widget.episodes == null ||
        _currentEpIndex < 0 ||
        _currentEpIndex >= widget.episodes!.length) {
      return false;
    }
    final ep = widget.episodes![_currentEpIndex];
    if (ep['backupSources'] != null) {
      try {
        final backups = jsonDecode(ep['backupSources']!) as List;
        if (_currentBackupIndex < backups.length) {
          final nextSource = backups[_currentBackupIndex];
          final nextUrl = nextSource['url']?.toString() ?? '';
          if (nextUrl.isNotEmpty) {
            _currentBackupIndex++;
            _showOsd(text: '⚡ 主源受阻，已自动平滑切换至备用线路 ', icon: Icons.shuffle);
            await Future.delayed(const Duration(milliseconds: 350));
            _initPlayer(nextUrl);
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
    if (lower.contains('.html') ||
        lower.contains('.htm') ||
        lower.contains('qkwplay') ||
        urlLower.contains('.html') ||
        urlLower.contains('.htm') ||
        urlLower.contains('qkwplay')) {
      return '当前线路该集源站暂无直链数据，建议返回详情页切换至其他线路（推荐【全看秒播源】、【超清源】等）。';
    }
    if (lower.contains('source ip is forbidden') ||
        lower.contains('ip is forbidden')) {
      return '播放源拒绝访问：当前网络出口 IP 受限或受节点风控，请尝试关闭代理/梯子后重试。';
    }
    if (lower.contains('403') || lower.contains('forbidden')) {
      return '播放源拒绝访问 (403)：鉴权已过期或受防盗链限制，请返回刷新详情页或切换其他片源。';
    }
    if (lower.contains('404') || lower.contains('not found')) {
      return '视频资源不存在 (404)，请尝试切换其他线路或片源。';
    }
    if (lower.startsWith('failed to open') &&
        (urlLower.contains('auth_key=') ||
            urlLower.contains('token=') ||
            urlLower.contains('sign=') ||
            urlLower.contains('expires='))) {
      return '播放源加载受阻：该地址包含限时鉴权参数（可能已过期或受防盗链限制），请返回刷新详情页或切换其他片源。';
    }
    if (lower.contains('timed out') ||
        lower.contains('timeout') ||
        lower.contains('connection')) {
      return '网络连接超时或被重置，请检查网络或切换其他片源。';
    }
    return trimmed.isNotEmpty ? trimmed : '媒体流加载失败';
  }

  void _retryCurrentEpisode() {
    _currentBackupIndex = 0;
    _failedTrackUrls.clear();
    setState(() {
      _playbackError = null;
      _isBuffering = true;
    });
    final target =
        (widget.episodes != null && _currentEpIndex < widget.episodes!.length)
            ? (widget.episodes![_currentEpIndex]['url'] ?? widget.videoUrl)
            : widget.videoUrl;
    _initPlayer(target);
  }

  void _switchEpisode(int index) {
    _currentBackupIndex = 0;
    _hasRetriedLazyResolve = false;
    if (widget.episodes == null ||
        index < 0 ||
        index >= widget.episodes!.length) return;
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
    return (displayPos ~/ _episodePageSize)
        .clamp(0, (totalCount - 1) ~/ _episodePageSize);
  }

  void _openEpisodeDrawer() {
    final total = widget.episodes?.length ?? 0;
    setState(() {
      _showEpisodeDrawer = true;
      _episodeRangeIndex =
          _rangeIndexForEpisode(_currentEpIndex, total, _isEpisodesReversed);
    });
    _hideControlsTimer?.cancel();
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
        await _windowChannel
            .invokeMethod('setFullscreen', {'fullscreen': fullscreen});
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
    VideoPipManager.instance.isInSystemPip.removeListener(_onSystemPipChanged);
    VideoPipManager.instance.setAutoPipOnLeave(false);
    DeviceProfile.playerFullscreenNotifier.value = false;
    if (_isFullscreen) {
      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      } else if (!kIsWeb && Platform.isWindows) {
        _windowChannel.invokeMethod(
            'setFullscreen', {'fullscreen': false}).catchError((_) {});
      }
    }
    _hideControlsTimer?.cancel();
    _osdTimer?.cancel();
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _subscriptions.clear();
    _keyboardFocusNode.dispose();

    // 脱机静默记录足迹 (规范 6.3: 处于断点恢复就绪对齐期间严禁记录，避免用户未完全加载即退出将历史覆写成 0 秒)
    if (!_isResumePending &&
        _position.inSeconds > 5 &&
        widget.detailUrl != null) {
      final epTitle =
          widget.episodes != null && _currentEpIndex < widget.episodes!.length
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

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final screenWidth = media.size.width;
    final screenHeight = media.size.height;
    final isTv = DeviceProfile.isTv(context);
    final isSmallScreen = screenWidth < 600;

    return Scaffold(
      backgroundColor: Colors.black,
      body: KeyboardListener(
        focusNode: _keyboardFocusNode,
        autofocus: true,
        onKeyEvent: (KeyEvent event) {
          if (event is! KeyDownEvent) return;
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.space ||
              key == LogicalKeyboardKey.keyK) {
            _handleDoubleTap();
          } else if (key == LogicalKeyboardKey.keyM) {
            _toggleMute();
          } else if (key == LogicalKeyboardKey.keyD) {
            setState(() => _danmakuEnabled = !_danmakuEnabled);
            _showOsd(
              text: _danmakuEnabled ? '弹幕已开启' : '弹幕已关闭',
              icon: _danmakuEnabled ? Icons.comment : Icons.comments_disabled,
            );
          } else if (key == LogicalKeyboardKey.bracketLeft &&
              _currentEpIndex > 0) {
            _switchEpisode(_currentEpIndex - 1);
          } else if (key == LogicalKeyboardKey.bracketRight &&
              widget.episodes != null &&
              _currentEpIndex + 1 < widget.episodes!.length) {
            _switchEpisode(_currentEpIndex + 1);
          } else if (key == LogicalKeyboardKey.arrowLeft) {
            _isResumePending = false;
            _hasAppliedResume = true;
            final target = _position - const Duration(seconds: 10);
            _player.seek(target < Duration.zero ? Duration.zero : target);
            _showOsd(text: '快退 10 秒', icon: Icons.fast_rewind);
          } else if (key == LogicalKeyboardKey.arrowRight) {
            _isResumePending = false;
            _hasAppliedResume = true;
            final target = _position + const Duration(seconds: 10);
            _player.seek(target > _duration ? _duration : target);
            _showOsd(text: '快进 10 秒', icon: Icons.fast_forward);
          } else if (key == LogicalKeyboardKey.arrowUp) {
            final newVol = (_volume + 10.0).clamp(0.0, 100.0);
            setState(() => _volume = newVol);
            _player.setVolume(newVol);
            _showOsd(text: '音量 ${newVol.toInt()}%', icon: Icons.volume_up);
          } else if (key == LogicalKeyboardKey.arrowDown) {
            final newVol = (_volume - 10.0).clamp(0.0, 100.0);
            setState(() => _volume = newVol);
            _player.setVolume(newVol);
            _showOsd(
                text: '音量 ${newVol.toInt()}%',
                icon: newVol == 0 ? Icons.volume_off : Icons.volume_down);
          } else if (key == LogicalKeyboardKey.keyF ||
              key == LogicalKeyboardKey.f11) {
            _setFullscreen(!_isFullscreen);
          } else if (key == LogicalKeyboardKey.escape) {
            if (_isFullscreen) {
              _setFullscreen(false);
            } else {
              Navigator.maybePop(context);
            }
          }
        },
        child: MouseRegion(
          onHover: (_) {
            if (_isLocked || _showEpisodeDrawer) return;
            if (!_showControls) {
              setState(() => _showControls = true);
            }
            _startHideTimer();
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggleControls,
            onDoubleTap: _handleDoubleTap,
            onLongPressStart: _handleLongPressStart,
            onLongPressEnd: _handleLongPressEnd,
            onVerticalDragStart: (d) =>
                _handleVerticalDragStart(d, screenWidth),
            onVerticalDragUpdate: (d) =>
                _handleVerticalDragUpdate(d, screenHeight),
            onVerticalDragEnd: _handleDragEnd,
            onHorizontalDragStart: _handleHorizontalDragStart,
            onHorizontalDragUpdate: (d) =>
                _handleHorizontalDragUpdate(d, screenWidth),
            onHorizontalDragEnd: _handleDragEnd,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // 1. 核心视频渲染图层 (禁用 media_kit 默认红条控件，完全由自定义控栏接管)
                Center(
                  child: _isInitialized
                      ? Video(
                          controller: _controller,
                          fit: _fitMode,
                          controls: NoVideoControls,
                        )
                      : const CircularProgressIndicator(color: Colors.white),
                ),

                // 2. 弹幕悬浮轨道图层 (60fps 轨道式渲染)
                DanmakuView(
                  danmakuList: _danmakuList,
                  currentPosition: _position,
                  enabled: _danmakuEnabled,
                  opacity: _danmakuOpacity,
                  fontSize: _danmakuFontSize,
                ),

                // 3. 屏幕亮度遮罩
                IgnorePointer(
                  child: Container(
                    color: Colors.black.withOpacity((1.0 - _brightness) * 0.75),
                  ),
                ),

                // 3.5 缓冲中提示指示器
                if (_isInitialized && _isBuffering && _playbackError == null)
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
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
                            child: CircularProgressIndicator(
                                strokeWidth: 2.2, color: Colors.white),
                          ),
                          SizedBox(width: 10),
                          Text('正在缓冲...',
                              style:
                                  TextStyle(color: Colors.white, fontSize: 13)),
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
                          const Icon(Icons.error_outline_rounded,
                              color: Colors.orangeAccent, size: 36),
                          const SizedBox(height: 10),
                          const Text(
                            '视频加载受阻',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _playbackError!,
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 12),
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
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 14),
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

                // 6. 顶部渐变标题栏与工具条
                if (_showControls && !_isLocked && !_inSystemPip)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: (_) => _startHideTimer(),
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
                              IconButton(
                                icon: const Icon(Icons.arrow_back,
                                    color: Colors.white),
                                padding: const EdgeInsets.all(4),
                                constraints: const BoxConstraints(),
                                onPressed: () => Navigator.of(context).pop(),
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
                                    if (widget.episodes != null &&
                                        _currentEpIndex <
                                            widget.episodes!.length)
                                      Text(
                                        _cleanEpTitle(
                                            widget.episodes![_currentEpIndex],
                                            _currentEpIndex),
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
                                // 小屏幕/竖屏：保留核心 DLNA投屏、弹幕开关与播放设置更多菜单
                                IconButton(
                                  icon: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      const Icon(Icons.cast,
                                          color: Colors.white, size: 22),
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
                                  padding: const EdgeInsets.all(6),
                                  constraints: const BoxConstraints(),
                                  tooltip: DlnaService.instance.isCasting
                                      ? '投屏控制'
                                      : 'DLNA 投屏',
                                  onPressed: () {
                                    CastControlSheet.show(
                                      context,
                                      videoUrl: _resolvedPlayUrl ??
                                          _currentTrack?.url ??
                                          widget.videoUrl,
                                      title: widget.title,
                                      onCastStarted: () {
                                        _player.pause();
                                      },
                                    );
                                  },
                                ),
                                const SizedBox(width: 6),
                                IconButton(
                                  icon: Icon(
                                    _danmakuEnabled
                                        ? Icons.comment
                                        : Icons.comments_disabled_outlined,
                                    color: _danmakuEnabled
                                        ? Colors.white
                                        : Colors.white54,
                                    size: 22,
                                  ),
                                  padding: const EdgeInsets.all(6),
                                  constraints: const BoxConstraints(),
                                  tooltip: '弹幕开关',
                                  onPressed: () {
                                    setState(() =>
                                        _danmakuEnabled = !_danmakuEnabled);
                                    _showOsd(
                                      text: _danmakuEnabled ? '弹幕已开启' : '弹幕已关闭',
                                      icon: _danmakuEnabled
                                          ? Icons.comment
                                          : Icons.comments_disabled,
                                    );
                                  },
                                ),
                                const SizedBox(width: 6),
                                IconButton(
                                  icon: const Icon(Icons.more_vert_rounded,
                                      color: Colors.white, size: 22),
                                  padding: const EdgeInsets.all(6),
                                  constraints: const BoxConstraints(),
                                  tooltip: '播放设置',
                                  onPressed: () =>
                                      _showPlayerMoreSettingsSheet(context),
                                ),
                              ] else ...[
                                // 大屏幕/宽屏全屏：平铺展开所有功能按钮
                                IconButton(
                                  icon: const Icon(
                                      Icons.picture_in_picture_alt_rounded,
                                      color: Colors.white),
                                  tooltip: '应用内小窗',
                                  onPressed: _enterInAppMiniWindow,
                                ),
                                if (_systemPipSupported)
                                  IconButton(
                                    icon: const Icon(
                                        Icons.picture_in_picture_rounded,
                                        color: Colors.white),
                                    tooltip: '系统画中画 (切出桌面)',
                                    onPressed: () => VideoPipManager.instance
                                        .enterSystemPip(),
                                  ),
                                // DLNA 大屏投屏
                                IconButton(
                                  icon: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      const Icon(Icons.cast,
                                          color: Colors.white),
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
                                  tooltip: DlnaService.instance.isCasting
                                      ? '投屏控制'
                                      : 'DLNA 投屏',
                                  onPressed: () {
                                    CastControlSheet.show(
                                      context,
                                      videoUrl: _resolvedPlayUrl ??
                                          _currentTrack?.url ??
                                          widget.videoUrl,
                                      title: widget.title,
                                      onCastStarted: () {
                                        _player.pause();
                                      },
                                    );
                                  },
                                ),
                                // 弹幕开关与偏好设置
                                IconButton(
                                  icon: Icon(
                                    _danmakuEnabled
                                        ? Icons.comment
                                        : Icons.comments_disabled_outlined,
                                    color: _danmakuEnabled
                                        ? Colors.white
                                        : Colors.white54,
                                  ),
                                  tooltip: '弹幕开关',
                                  onPressed: () {
                                    setState(() =>
                                        _danmakuEnabled = !_danmakuEnabled);
                                    _showOsd(
                                      text: _danmakuEnabled ? '弹幕已开启' : '弹幕已关闭',
                                      icon: _danmakuEnabled
                                          ? Icons.comment
                                          : Icons.comments_disabled,
                                    );
                                  },
                                ),
                                IconButton(
                                  icon: const Icon(Icons.tune_rounded,
                                      color: Colors.white, size: 20),
                                  tooltip: '弹幕设置',
                                  onPressed: _showDanmakuSettingsSheet,
                                ),
                                // M3U8 Master 码率感知与画质切换 (规范 6.3)
                                if (_m3u8Tracks.isNotEmpty)
                                  PopupMenuButton<M3u8Track>(
                                    icon: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: Colors.white24,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        _currentTrack?.label ?? '画质',
                                        style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                    tooltip: '画质清晰度',
                                    onSelected: _switchTrack,
                                    itemBuilder: (_) => _m3u8Tracks.map((t) {
                                      final isCur = t.url == _currentTrack?.url;
                                      return PopupMenuItem(
                                        value: t,
                                        child: Row(
                                          children: [
                                            if (isCur) ...[
                                              const Icon(Icons.check,
                                                  size: 16,
                                                  color: Colors.indigo),
                                              const SizedBox(width: 6),
                                            ],
                                            Text(
                                              t.label,
                                              style: TextStyle(
                                                fontWeight: isCur
                                                    ? FontWeight.bold
                                                    : FontWeight.normal,
                                                color: isCur
                                                    ? Colors.indigo
                                                    : null,
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    }).toList(),
                                  ),
                                // 画面裁切比例
                                PopupMenuButton<BoxFit>(
                                  icon: const Icon(Icons.aspect_ratio,
                                      color: Colors.white),
                                  tooltip: '画面比例',
                                  onSelected: (fit) =>
                                      setState(() => _fitMode = fit),
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(
                                        value: BoxFit.contain,
                                        child: Text('默认比例保持黑边')),
                                    PopupMenuItem(
                                        value: BoxFit.cover,
                                        child: Text('铺满裁剪消除黑边')),
                                    PopupMenuItem(
                                        value: BoxFit.fill,
                                        child: Text('强制拉伸')),
                                  ],
                                ),
                                // 播放倍速
                                PopupMenuButton<double>(
                                  icon: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      border: Border.all(color: Colors.white70),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      '$_playbackRate倍速',
                                      style: const TextStyle(
                                          color: Colors.white, fontSize: 11),
                                    ),
                                  ),
                                  tooltip: '播放倍速',
                                  onSelected: (rate) {
                                    setState(() => _playbackRate = rate);
                                    _player.setRate(rate);
                                    _showOsd(
                                        text: '${rate}x 倍速', icon: Icons.speed);
                                  },
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(
                                        value: 0.5, child: Text('0.5倍速 慢放')),
                                    PopupMenuItem(
                                        value: 0.75, child: Text('0.75倍速')),
                                    PopupMenuItem(
                                        value: 1.0, child: Text('1.0倍速 正常')),
                                    PopupMenuItem(
                                        value: 1.25, child: Text('1.25倍速')),
                                    PopupMenuItem(
                                        value: 1.5, child: Text('1.5倍速')),
                                    PopupMenuItem(
                                        value: 2.0, child: Text('2.0倍速 极速')),
                                    PopupMenuItem(
                                        value: 3.0, child: Text('3.0倍速 飞驰')),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                // 7. 底部控制栏与选集
                if (_showControls &&
                    !_isLocked &&
                    _isInitialized &&
                    !_inSystemPip)
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: (_) => _startHideTimer(),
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
                              Row(
                                children: [
                                  Text(
                                    _formatDuration(_position),
                                    style: TextStyle(
                                      color: Colors.white70,
                                      fontSize: isSmallScreen ? 11.5 : 13,
                                    ),
                                  ),
                                  Expanded(
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        if (_danmakuList.isNotEmpty &&
                                            _duration.inSeconds > 0)
                                          Padding(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 14),
                                            child: DanmakuHeatmap(
                                              danmakuList: _danmakuList,
                                              duration: _duration,
                                              height: isSmallScreen ? 18 : 22,
                                              waveColor: Theme.of(context)
                                                  .colorScheme
                                                  .primary
                                                  .withOpacity(0.45),
                                            ),
                                          ),
                                        SliderTheme(
                                          data:
                                              SliderTheme.of(context).copyWith(
                                            thumbShape: RoundSliderThumbShape(
                                                enabledThumbRadius:
                                                    isSmallScreen ? 5 : 6),
                                            overlayShape:
                                                RoundSliderOverlayShape(
                                                    overlayRadius: isSmallScreen
                                                        ? 10
                                                        : 12),
                                            activeTrackColor: Theme.of(context)
                                                .colorScheme
                                                .primary,
                                            secondaryActiveTrackColor:
                                                Colors.white54,
                                            inactiveTrackColor: Colors.white24,
                                            thumbColor: Colors.white,
                                          ),
                                          child: Slider(
                                            value: _position.inSeconds
                                                .clamp(0, _duration.inSeconds)
                                                .toDouble(),
                                            secondaryTrackValue:
                                                _duration.inSeconds > 0
                                                    ? _bufferPosition.inSeconds
                                                        .clamp(0,
                                                            _duration.inSeconds)
                                                        .toDouble()
                                                    : 0.0,
                                            max: _duration.inSeconds > 0
                                                ? _duration.inSeconds.toDouble()
                                                : 1.0,
                                            onChanged: (val) {
                                              _isResumePending = false;
                                              _hasAppliedResume = true;
                                              _player.seek(Duration(
                                                  seconds: val.toInt()));
                                              _startHideTimer();
                                            },
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    _formatDuration(_duration),
                                    style: TextStyle(
                                      color: Colors.white70,
                                      fontSize: isSmallScreen ? 11.5 : 13,
                                    ),
                                  ),
                                ],
                              ),
                              if (isSmallScreen) ...[
                                // 小屏幕/竖屏自适应控制行 (避免 Expanded 僵硬挤压导致 RenderFlex 溢出)
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (widget.episodes != null &&
                                            widget.episodes!.length > 1)
                                          IconButton(
                                            icon: Icon(
                                              Icons.skip_previous_rounded,
                                              color: _currentEpIndex > 0
                                                  ? Colors.white
                                                  : Colors.white30,
                                              size: 26,
                                            ),
                                            padding: const EdgeInsets.all(4),
                                            constraints: const BoxConstraints(),
                                            tooltip: '上一集',
                                            onPressed: _currentEpIndex > 0
                                                ? () => _switchEpisode(
                                                    _currentEpIndex - 1)
                                                : null,
                                          ),
                                        if (screenWidth >= 380) ...[
                                          const SizedBox(width: 8),
                                          IconButton(
                                            icon: const Icon(Icons.replay_10,
                                                color: Colors.white, size: 24),
                                            padding: const EdgeInsets.all(4),
                                            constraints: const BoxConstraints(),
                                            tooltip: '快退 10 秒',
                                            onPressed: () {
                                              _isResumePending = false;
                                              _hasAppliedResume = true;
                                              _player.seek(_position -
                                                  const Duration(seconds: 10));
                                              _startHideTimer();
                                            },
                                          ),
                                        ],
                                        const SizedBox(width: 8),
                                        IconButton(
                                          icon: Icon(
                                            _isPlaying
                                                ? Icons.pause_circle_filled
                                                : Icons.play_circle_filled,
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
                                            icon: const Icon(Icons.forward_10,
                                                color: Colors.white, size: 24),
                                            padding: const EdgeInsets.all(4),
                                            constraints: const BoxConstraints(),
                                            tooltip: '快进 10 秒',
                                            onPressed: () {
                                              _isResumePending = false;
                                              _hasAppliedResume = true;
                                              _player.seek(_position +
                                                  const Duration(seconds: 10));
                                              _startHideTimer();
                                            },
                                          ),
                                        ],
                                        if (widget.episodes != null &&
                                            widget.episodes!.length > 1) ...[
                                          const SizedBox(width: 8),
                                          IconButton(
                                            icon: Icon(
                                              Icons.skip_next_rounded,
                                              color: _currentEpIndex + 1 <
                                                      widget.episodes!.length
                                                  ? Colors.white
                                                  : Colors.white30,
                                              size: 26,
                                            ),
                                            padding: const EdgeInsets.all(4),
                                            constraints: const BoxConstraints(),
                                            tooltip: '下一集',
                                            onPressed: _currentEpIndex + 1 <
                                                    widget.episodes!.length
                                                ? () => _switchEpisode(
                                                    _currentEpIndex + 1)
                                                : null,
                                          ),
                                        ],
                                      ],
                                    ),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (widget.episodes != null &&
                                            widget.episodes!.isNotEmpty)
                                          if (screenWidth >= 480)
                                            TextButton.icon(
                                              style: TextButton.styleFrom(
                                                foregroundColor: Colors.white,
                                                backgroundColor: Colors.white24,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 10,
                                                        vertical: 4),
                                                visualDensity:
                                                    VisualDensity.compact,
                                              ),
                                              icon: const Icon(Icons.list,
                                                  size: 16),
                                              label: Text(
                                                  '选集 (${widget.episodes!.length})',
                                                  style: const TextStyle(
                                                      fontSize: 12)),
                                              onPressed: _openEpisodeDrawer,
                                            )
                                          else
                                            IconButton(
                                              icon: const Icon(
                                                  Icons
                                                      .format_list_bulleted_rounded,
                                                  color: Colors.white,
                                                  size: 24),
                                              padding: const EdgeInsets.all(4),
                                              constraints:
                                                  const BoxConstraints(),
                                              tooltip:
                                                  '选集 (${widget.episodes!.length})',
                                              onPressed: _openEpisodeDrawer,
                                            ),
                                        const SizedBox(width: 10),
                                        IconButton(
                                          icon: Icon(
                                            _isFullscreen
                                                ? Icons.fullscreen_exit
                                                : Icons.fullscreen,
                                            color: Colors.white,
                                            size: 26,
                                          ),
                                          padding: const EdgeInsets.all(4),
                                          constraints: const BoxConstraints(),
                                          tooltip:
                                              _isFullscreen ? '退出全屏' : '全屏播放',
                                          onPressed: () =>
                                              _setFullscreen(!_isFullscreen),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ] else ...[
                                // 大屏幕/宽屏全屏：居中对称控制行
                                Row(
                                  children: [
                                    const Expanded(child: SizedBox.shrink()),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (widget.episodes != null &&
                                            widget.episodes!.length > 1)
                                          IconButton(
                                            icon: Icon(
                                              Icons.skip_previous_rounded,
                                              color: _currentEpIndex > 0
                                                  ? Colors.white
                                                  : Colors.white30,
                                              size: 28,
                                            ),
                                            tooltip: '上一集 ([)',
                                            onPressed: _currentEpIndex > 0
                                                ? () => _switchEpisode(
                                                    _currentEpIndex - 1)
                                                : null,
                                          ),
                                        IconButton(
                                          icon: const Icon(Icons.replay_10,
                                              color: Colors.white, size: 26),
                                          tooltip: '快退 10 秒',
                                          onPressed: () {
                                            _isResumePending = false;
                                            _hasAppliedResume = true;
                                            _player.seek(_position -
                                                const Duration(seconds: 10));
                                            _startHideTimer();
                                          },
                                        ),
                                        IconButton(
                                          icon: Icon(
                                            _isPlaying
                                                ? Icons.pause_circle_filled
                                                : Icons.play_circle_filled,
                                            color: Colors.white,
                                            size: 42,
                                          ),
                                          tooltip: _isPlaying
                                              ? '暂停 (Space)'
                                              : '播放 (Space)',
                                          onPressed: () {
                                            _player.playOrPause();
                                            _startHideTimer();
                                          },
                                        ),
                                        IconButton(
                                          icon: const Icon(Icons.forward_10,
                                              color: Colors.white, size: 26),
                                          tooltip: '快进 10 秒',
                                          onPressed: () {
                                            _isResumePending = false;
                                            _hasAppliedResume = true;
                                            _player.seek(_position +
                                                const Duration(seconds: 10));
                                            _startHideTimer();
                                          },
                                        ),
                                        if (widget.episodes != null &&
                                            widget.episodes!.length > 1)
                                          IconButton(
                                            icon: Icon(
                                              Icons.skip_next_rounded,
                                              color: _currentEpIndex + 1 <
                                                      widget.episodes!.length
                                                  ? Colors.white
                                                  : Colors.white30,
                                              size: 28,
                                            ),
                                            tooltip: '下一集 (])',
                                            onPressed: _currentEpIndex + 1 <
                                                    widget.episodes!.length
                                                ? () => _switchEpisode(
                                                    _currentEpIndex + 1)
                                                : null,
                                          ),
                                      ],
                                    ),
                                    Expanded(
                                      child: Align(
                                        alignment: Alignment.centerRight,
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            IconButton(
                                              icon: Icon(
                                                _isMuted || _volume <= 0
                                                    ? Icons.volume_off
                                                    : Icons.volume_up,
                                                color: _isMuted || _volume <= 0
                                                    ? Colors.orangeAccent
                                                    : Colors.white,
                                                size: 22,
                                              ),
                                              tooltip: '静音切换 (M)',
                                              onPressed: _toggleMute,
                                            ),
                                            if (widget.episodes != null &&
                                                widget.episodes!.isNotEmpty)
                                              TextButton.icon(
                                                style: TextButton.styleFrom(
                                                  foregroundColor: Colors.white,
                                                  backgroundColor:
                                                      Colors.white24,
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 12,
                                                      vertical: 6),
                                                ),
                                                icon: const Icon(Icons.list,
                                                    size: 18),
                                                label: Text(
                                                    '选集 (${widget.episodes!.length})'),
                                                onPressed: _openEpisodeDrawer,
                                              ),
                                            IconButton(
                                              icon: Icon(
                                                _isFullscreen
                                                    ? Icons.fullscreen_exit
                                                    : Icons.fullscreen,
                                                color: Colors.white,
                                                size: 24,
                                              ),
                                              tooltip: _isFullscreen
                                                  ? '退出全屏 (F / Esc)'
                                                  : '全屏播放 (F / F11)',
                                              onPressed: () => _setFullscreen(
                                                  !_isFullscreen),
                                            ),
                                          ],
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
    );
  }

  Widget _buildEpisodeDrawer(double screenWidth) {
    final allEps = widget.episodes!;
    final total = allEps.length;
    final rangeCount =
        total <= _episodePageSize ? 1 : ((total - 1) ~/ _episodePageSize) + 1;
    final safeRange = _episodeRangeIndex.clamp(0, rangeCount - 1);
    final startOffset = safeRange * _episodePageSize;
    final endOffset = (startOffset + _episodePageSize).clamp(0, total);
    final activeRange =
        _rangeIndexForEpisode(_currentEpIndex, total, _isEpisodesReversed);

    return Positioned(
      top: 0,
      bottom: 0,
      right: 0,
      width: screenWidth > 600
          ? 380
          : (screenWidth < 400 ? screenWidth * 0.9 : screenWidth * 0.82),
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
                          '剧集选集 (共 $total 集)',
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '正在播放: ${_cleanEpTitle(allEps[_currentEpIndex], _currentEpIndex)}',
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.primary,
                              fontSize: 11.5),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (rangeCount > 1 && safeRange != activeRange)
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: Theme.of(context).colorScheme.primary,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: () =>
                          setState(() => _episodeRangeIndex = activeRange),
                      child: const Text('定位当前', style: TextStyle(fontSize: 12)),
                    ),
                  IconButton(
                    icon: Icon(
                      _isEpisodesReversed
                          ? Icons.arrow_upward_rounded
                          : Icons.arrow_downward_rounded,
                      color: Colors.white70,
                      size: 19,
                    ),
                    tooltip: _isEpisodesReversed ? '切换为正序' : '切换为倒序',
                    onPressed: () {
                      setState(() {
                        _isEpisodesReversed = !_isEpisodesReversed;
                        _episodeRangeIndex = _rangeIndexForEpisode(
                            _currentEpIndex, total, _isEpisodesReversed);
                      });
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70),
                    onPressed: () => setState(() => _showEpisodeDrawer = false),
                  ),
                ],
              ),
              if (rangeCount > 1) ...[
                const SizedBox(height: 6),
                SizedBox(
                  height: 30,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: rangeCount,
                    separatorBuilder: (_, __) => const SizedBox(width: 6),
                    itemBuilder: (_, rIdx) {
                      final s = rIdx * _episodePageSize;
                      final e = (s + _episodePageSize).clamp(0, total);
                      final label = _isEpisodesReversed
                          ? '${total - s}-${total - e + 1}'
                          : '${s + 1}-$e';
                      final selected = rIdx == safeRange;
                      return ChoiceChip(
                        label:
                            Text(label, style: const TextStyle(fontSize: 11)),
                        selected: selected,
                        visualDensity: VisualDensity.compact,
                        labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                        onSelected: (_) =>
                            setState(() => _episodeRangeIndex = rIdx),
                      );
                    },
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
                    childAspectRatio: screenWidth < 450 ? 2.6 : 2.2,
                  ),
                  itemCount: endOffset - startOffset,
                  itemBuilder: (ctx, localIdx) {
                    final displayIdx = startOffset + localIdx;
                    final realIdx = _isEpisodesReversed
                        ? (total - 1 - displayIdx)
                        : displayIdx;
                    final ep = allEps[realIdx];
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
                              const Icon(Icons.equalizer_rounded,
                                  color: Colors.white, size: 13),
                              const SizedBox(width: 3),
                            ],
                            Flexible(
                              child: Text(
                                _cleanEpTitle(ep, realIdx),
                                style: TextStyle(
                                  color: isSelected
                                      ? Colors.white
                                      : Colors.white70,
                                  fontWeight: isSelected
                                      ? FontWeight.bold
                                      : FontWeight.normal,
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
                  },
                ),
              ),
            ],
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
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  ),
                  onPressed: () => _switchEpisode(nextIdx),
                  child: const Text('立即播放', style: TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                icon: const Icon(Icons.close_rounded,
                    size: 16, color: Colors.white70),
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
    );
  }
}
