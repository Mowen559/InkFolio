import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../core/device/device_profile.dart';
import '../../core/database/app_database.dart';
import '../../core/player/m3u8_quality_service.dart';
import '../../core/player/danmaku_service.dart';
import '../../core/sync/cloud_handoff_service.dart';
import '../../core/player/dlna_service.dart';
import '../components/tv_focusable_card.dart';
import '../components/danmaku_view.dart';
import '../components/danmaku_heatmap.dart';
import '../components/cast_control_sheet.dart';
import '../../core/engine/js_engine.dart';
import '../../core/router/hiker_action_parser.dart';

/// 移动端与电视端全功能流媒体大舞台 (遵循规范 6.3 码率置顶与弹幕双擎网关)
class PlayerPage extends StatefulWidget {
  final String videoUrl;
  final String title;
  final String? ruleTitle;
  final String? detailUrl;
  final List<Map<String, String>>? episodes;
  final int initialEpisodeIndex;

  const PlayerPage({
    super.key,
    required this.videoUrl,
    required this.title,
    this.ruleTitle,
    this.detailUrl,
    this.episodes,
    this.initialEpisodeIndex = 0,
  });

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late final Player _player;
  late final VideoController _controller;
  bool _isInitialized = false;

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
  bool _dismissAutoNext = false;

  // M3U8 Master 码率感知与画质列表 (规范 6.3)
  List<M3u8Track> _m3u8Tracks = [];
  M3u8Track? _currentTrack;
  Map<String, String> _currentHeaders = {};
  bool _listenersAttached = false;

  // 弹弹play 弹幕双擎 (规范 6.3)
  List<DanmakuItem> _danmakuList = [];
  bool _danmakuEnabled = true;
  double _danmakuOpacity = 0.85;
  double _danmakuFontSize = 15.0;

  final FocusNode _keyboardFocusNode = FocusNode();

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

    _player = Player();
    _controller = VideoController(_player);

    _initPlayer(widget.videoUrl);
    _loadDanmaku();
  }

  Future<void> _initPlayer(String targetUrl) async {
    // 监听播放状态、进度与总时长 (仅挂载一次，防止切换剧集重复监听)
    if (!_listenersAttached) {
      _listenersAttached = true;
      int lastSavedSec = 0;
      _player.stream.position.listen((pos) {
        if (mounted) {
          setState(() => _position = pos);
          if ((pos.inSeconds - lastSavedSec).abs() >= 5 && _duration.inSeconds > 0) {
            lastSavedSec = pos.inSeconds;
            _recordHistoryQuietly();
          }
        }
      });

      _player.stream.duration.listen((dur) {
        if (mounted) setState(() => _duration = dur);
      });

      _player.stream.completed.listen((completed) {
        if (completed && mounted && !_dismissAutoNext) {
          _handleAutoPlayNext();
        }
      });

      _player.stream.error.listen((err) {
        debugPrint('[PlayerPage] 播放流异常: $err');
        _tryFailoverToBackup();
      });

      _player.stream.playing.listen((playing) {
        if (mounted) setState(() => _isPlaying = playing);
      });
    }

    // 1. 规范 6.3：自动探查 M3U8 Master 物理码率，最高画质置顶作为第一顺位
    String playUrl = targetUrl.trim();

    final scriptAction = HikerActionParser.parseScriptAction(playUrl);
    if (scriptAction != null && widget.ruleTitle != null) {
      try {
        final rule = await AppDatabase.instance.getRuleByTitle(widget.ruleTitle!);
        if (rule != null) {
          final engine = HikerJsEngine(rule: rule);
          await engine.initSandbox(
            currentUrl: widget.detailUrl ?? rule.url,
            page: 1,
            input: scriptAction.baseUrl != 'hiker://empty' ? scriptAction.baseUrl : '',
          );
          final items = await engine.executeCode('js:${scriptAction.code}');
          engine.dispose();
          if (items.isNotEmpty && items.first.url != null && items.first.url!.isNotEmpty) {
            playUrl = items.first.url!;
          }
        }
      } catch (e) {
        debugPrint('[PlayerPage] lazyRule 解析异常: $e');
      }
    }

    if (playUrl.startsWith('video://')) {
      playUrl = playUrl.substring('video://'.length);
    }
    if (playUrl.startsWith('hiker://video')) {
      final u = Uri.tryParse(playUrl.startsWith('http') ? playUrl : 'http://mock$playUrl');
      playUrl = u?.queryParameters['url'] ?? playUrl.substring('hiker://video'.length);
    }

    // 剥离海阔自定义请求头 (;{Referer@...&&Origin@...})，避免直接传给 media_kit 导致 404
    final extracted = HikerActionParser.extractUrlAndHeaders(playUrl);
    String cleanUrl = extracted.url;
    _currentHeaders = extracted.headers;

    if (M3u8QualityService.instance.isM3u8(cleanUrl)) {
      final tracks = await M3u8QualityService.instance.fetchAndAnalyze(
        cleanUrl,
        headers: _currentHeaders,
      );
      if (tracks.isNotEmpty) {
        _m3u8Tracks = tracks;
        _currentTrack = tracks.firstWhere((t) => t.isDefault, orElse: () => tracks.first);
        cleanUrl = _currentTrack!.url;
      }
    }

    // 本地 file:// 路径标准化，兼容 Windows/Android libmpv 直接打开
    String openTarget = cleanUrl;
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

    await _player.open(
      Media(
        openTarget,
        httpHeaders: _currentHeaders.isNotEmpty ? _currentHeaders : null,
      ),
    );
    await _player.setRate(_playbackRate);

    // 自动恢复历史断点续播 (规范 6.3)
    try {
      final savedProgress = await AppDatabase.instance.getPlaybackProgress(widget.videoUrl);
      if (savedProgress != null && savedProgress > 3) {
        await _player.seek(Duration(seconds: savedProgress));
        if (mounted) {
          _showOsd(
            text: '已自动恢复到上次播放位置 ${_formatDuration(Duration(seconds: savedProgress))}',
            icon: Icons.history_rounded,
          );
        }
      }
    } catch (e) {
      debugPrint('[PlayerPage] 恢复播放进度失败: ' + e.toString());
    }

    if (mounted) {
      setState(() => _isInitialized = true);
      _startHideTimer();
    }
  }

  /// 后台静默加载弹幕 (Weeblify 镜像优先 + 官方签名通道热备)
  Future<void> _loadDanmaku() async {
    final epTitle = widget.episodes != null && _currentEpIndex < widget.episodes!.length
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
    });

    _showOsd(text: '切换至: ${track.label}', icon: Icons.high_quality);
    final extracted = HikerActionParser.extractUrlAndHeaders(
      track.url,
      initialHeaders: _currentHeaders,
    );
    await _player.open(
      Media(
        extracted.url,
        httpHeaders: extracted.headers.isNotEmpty ? extracted.headers : null,
      ),
    );
    if (curPos > Duration.zero) {
      await _player.seek(curPos);
    }
  }

  void _startHideTimer() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 4), () {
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
    if (widget.episodes != null && _currentEpIndex + 1 < widget.episodes!.length) {
      final nextIdx = _currentEpIndex + 1;
      final nextEp = widget.episodes![nextIdx];
      _showOsd(
        text: '即将自动连播: ' + (nextEp['title'] ?? '第${nextIdx + 1}集'),
        icon: Icons.skip_next_rounded,
      );
      _switchEpisode(nextIdx);
    } else {
      _showOsd(text: '已播放完毕全部剧集', icon: Icons.done_all_rounded);
    }
  }

  /// 静默增量记录断点历史
  void _recordHistoryQuietly() {
    if (_position.inSeconds > 3 && widget.detailUrl != null) {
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

  void _handleVerticalDragUpdate(DragUpdateDetails details, double screenHeight) {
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

  void _handleHorizontalDragUpdate(DragUpdateDetails details, double screenWidth) {
    if (_isLocked || _dragMode != 'horizontal') return;
    final deltaX = details.localPosition.dx - _dragStartX;
    final secondsDelta = (deltaX / screenWidth * 90).toInt();
    final target = _position + Duration(seconds: secondsDelta);
    _seekTarget = target < Duration.zero ? Duration.zero : (target > _duration ? _duration : target);

    final sign = secondsDelta >= 0 ? '+' : '';
    _showOsd(
      text: '[$sign${secondsDelta}秒] ${_formatDuration(_seekTarget)} / ${_formatDuration(_duration)}',
      icon: secondsDelta >= 0 ? Icons.fast_forward : Icons.fast_rewind,
    );
  }

  void _handleDragEnd(DragEndDetails details) {
    if (_dragMode == 'horizontal' && !_isLocked) {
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

  void _tryFailoverToBackup() {
    if (widget.episodes == null || _currentEpIndex < 0 || _currentEpIndex >= widget.episodes!.length) return;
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
            _initPlayer(nextUrl);
            return;
          }
        }
      } catch (_) {}
    }
  }

  void _switchEpisode(int index) {
    _currentBackupIndex = 0;
    if (widget.episodes == null || index < 0 || index >= widget.episodes!.length) return;
    final ep = widget.episodes![index];
    final newUrl = ep['url'] ?? '';
    if (newUrl.isEmpty) return;

    setState(() {
      _currentEpIndex = index;
      _showEpisodeDrawer = false;
      _dismissAutoNext = false;
    });

    _showOsd(text: '正在切换: ${ep['title'] ?? '第${index + 1}集'}');
    _initPlayer(newUrl);
    _loadDanmaku();
  }

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (d.inHours > 0) {
      return '${d.inHours}:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }

  @override
  void dispose() {
    _hideControlsTimer?.cancel();
    _osdTimer?.cancel();
    _keyboardFocusNode.dispose();

    // 脱机静默记录足迹
    if (_position.inSeconds > 5 && widget.detailUrl != null) {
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
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final screenWidth = media.size.width;
    final screenHeight = media.size.height;
    final isTv = DeviceProfile.isTv(context);

    return Scaffold(
      backgroundColor: Colors.black,
      body: KeyboardListener(
        focusNode: _keyboardFocusNode,
        autofocus: true,
        onKeyEvent: (KeyEvent event) {
          if (event is! KeyDownEvent) return;
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.space) {
            _handleDoubleTap();
          } else if (key == LogicalKeyboardKey.arrowLeft) {
            final target = _position - const Duration(seconds: 10);
            _player.seek(target < Duration.zero ? Duration.zero : target);
            _showOsd(text: '快退 10 秒', icon: Icons.fast_rewind);
          } else if (key == LogicalKeyboardKey.arrowRight) {
            final target = _position + const Duration(seconds: 10);
            _player.seek(target > _duration ? _duration : target);
            _showOsd(text: '快进 10 秒', icon: Icons.fast_forward);
          } else if (key == LogicalKeyboardKey.arrowUp) {
            final newVol = (_volume + 10.0).clamp(0.0, 100.0);
            setState(() => _volume = newVol);
            _player.setVolume(newVol);
            _showOsd(text: '音量 ' + newVol.toInt().toString() + '%', icon: Icons.volume_up);
          } else if (key == LogicalKeyboardKey.arrowDown) {
            final newVol = (_volume - 10.0).clamp(0.0, 100.0);
            setState(() => _volume = newVol);
            _player.setVolume(newVol);
            _showOsd(text: '音量 ' + newVol.toInt().toString() + '%', icon: newVol == 0 ? Icons.volume_off : Icons.volume_down);
          } else if (key == LogicalKeyboardKey.escape) {
            Navigator.maybePop(context);
          }
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleControls,
          onDoubleTap: _handleDoubleTap,
          onLongPressStart: _handleLongPressStart,
          onLongPressEnd: _handleLongPressEnd,
          onVerticalDragStart: (d) => _handleVerticalDragStart(d, screenWidth),
          onVerticalDragUpdate: (d) => _handleVerticalDragUpdate(d, screenHeight),
          onVerticalDragEnd: _handleDragEnd,
          onHorizontalDragStart: _handleHorizontalDragStart,
          onHorizontalDragUpdate: (d) => _handleHorizontalDragUpdate(d, screenWidth),
          onHorizontalDragEnd: _handleDragEnd,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 1. 核心视频渲染图层
              Center(
                child: _isInitialized
                    ? Video(controller: _controller, fit: _fitMode)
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
              if (_showControls)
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
              if (_showControls && !_isLocked)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
                            icon: const Icon(Icons.arrow_back, color: Colors.white),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.title,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (widget.episodes != null && _currentEpIndex < widget.episodes!.length)
                                  Text(
                                    widget.episodes![_currentEpIndex]['title'] ?? '第${_currentEpIndex + 1}集',
                                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                                  ),
                              ],
                            ),
                          ),
                          // DLNA 大屏投屏
                          IconButton(
                            icon: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                const Icon(Icons.cast, color: Colors.white),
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
                                videoUrl: _currentTrack?.url ?? widget.videoUrl,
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
                              _danmakuEnabled ? Icons.comment : Icons.comments_disabled_outlined,
                              color: _danmakuEnabled ? Colors.white : Colors.white54,
                            ),
                            tooltip: '弹幕开关',
                            onPressed: () {
                              setState(() => _danmakuEnabled = !_danmakuEnabled);
                              _showOsd(
                                text: _danmakuEnabled ? '弹幕已开启' : '弹幕已关闭',
                                icon: _danmakuEnabled ? Icons.comment : Icons.comments_disabled,
                              );
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.tune_rounded, color: Colors.white, size: 20),
                            tooltip: '弹幕设置',
                            onPressed: _showDanmakuSettingsSheet,
                          ),
                          // M3U8 Master 码率感知与画质切换 (规范 6.3)
                          if (_m3u8Tracks.isNotEmpty)
                            PopupMenuButton<M3u8Track>(
                              icon: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: Colors.white24,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  _currentTrack?.label ?? '画质',
                                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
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
                                        const Icon(Icons.check, size: 16, color: Colors.indigo),
                                        const SizedBox(width: 6),
                                      ],
                                      Text(
                                        t.label,
                                        style: TextStyle(
                                          fontWeight: isCur ? FontWeight.bold : FontWeight.normal,
                                          color: isCur ? Colors.indigo : null,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }).toList(),
                            ),
                          // 画面裁切比例
                          PopupMenuButton<BoxFit>(
                            icon: const Icon(Icons.aspect_ratio, color: Colors.white),
                            tooltip: '画面比例',
                            onSelected: (fit) => setState(() => _fitMode = fit),
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: BoxFit.contain, child: Text('默认比例保持黑边')),
                              PopupMenuItem(value: BoxFit.cover, child: Text('铺满裁剪消除黑边')),
                              PopupMenuItem(value: BoxFit.fill, child: Text('强制拉伸')),
                            ],
                          ),
                          // 播放倍速
                          PopupMenuButton<double>(
                            icon: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                border: Border.all(color: Colors.white70),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '${_playbackRate}倍速',
                                style: const TextStyle(color: Colors.white, fontSize: 11),
                              ),
                            ),
                            tooltip: '播放倍速',
                            onSelected: (rate) {
                              setState(() => _playbackRate = rate);
                              _player.setRate(rate);
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 0.75, child: Text('0.75倍速')),
                              PopupMenuItem(value: 1.0, child: Text('1.0倍速 正常')),
                              PopupMenuItem(value: 1.25, child: Text('1.25倍速')),
                              PopupMenuItem(value: 1.5, child: Text('1.5倍速')),
                              PopupMenuItem(value: 2.0, child: Text('2.0倍速 极速')),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

              // 7. 底部控制栏与选集
              if (_showControls && !_isLocked && _isInitialized)
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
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
                                style: const TextStyle(color: Colors.white70, fontSize: 13),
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
                                          height: 22,
                                          waveColor: Theme.of(context).colorScheme.primary.withOpacity(0.45),
                                        ),
                                      ),
                                    SliderTheme(
                                      data: SliderTheme.of(context).copyWith(
                                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                                        overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                                        activeTrackColor: Theme.of(context).colorScheme.primary,
                                        inactiveTrackColor: Colors.white24,
                                        thumbColor: Colors.white,
                                      ),
                                      child: Slider(
                                        value: _position.inSeconds.clamp(0, _duration.inSeconds).toDouble(),
                                        max: _duration.inSeconds > 0 ? _duration.inSeconds.toDouble() : 1.0,
                                        onChanged: (val) {
                                          _player.seek(Duration(seconds: val.toInt()));
                                          _startHideTimer();
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                _formatDuration(_duration),
                                style: const TextStyle(color: Colors.white70, fontSize: 13),
                              ),
                            ],
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.replay_10, color: Colors.white, size: 26),
                                onPressed: () {
                                  _player.seek(_position - const Duration(seconds: 10));
                                  _startHideTimer();
                                },
                              ),
                              IconButton(
                                icon: Icon(
                                  _isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled,
                                  color: Colors.white,
                                  size: 42,
                                ),
                                onPressed: () {
                                  _player.playOrPause();
                                  _startHideTimer();
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.forward_10, color: Colors.white, size: 26),
                                onPressed: () {
                                  _player.seek(_position + const Duration(seconds: 10));
                                  _startHideTimer();
                                },
                              ),
                              if (widget.episodes != null && widget.episodes!.isNotEmpty)
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    backgroundColor: Colors.white24,
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  ),
                                  icon: const Icon(Icons.list, size: 18),
                                  label: const Text('选集'),
                                  onPressed: () {
                                    setState(() => _showEpisodeDrawer = true);
                                    _hideControlsTimer?.cancel();
                                  },
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

              // 8. 剧集选集滑出面板
              if (_showEpisodeDrawer && widget.episodes != null)
                Positioned(
                  top: 0,
                  bottom: 0,
                  right: 0,
                  width: screenWidth > 600 ? 340 : screenWidth * 0.75,
                  child: Container(
                    color: Colors.black.withOpacity(0.92),
                    padding: const EdgeInsets.all(16),
                    child: SafeArea(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                '剧集选集',
                                style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                              ),
                              IconButton(
                                icon: const Icon(Icons.close, color: Colors.white70),
                                onPressed: () => setState(() => _showEpisodeDrawer = false),
                              ),
                            ],
                          ),
                          const Divider(color: Colors.white24),
                          Expanded(
                            child: GridView.builder(
                              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 3,
                                mainAxisSpacing: 10,
                                crossAxisSpacing: 10,
                                childAspectRatio: 2.2,
                              ),
                              itemCount: widget.episodes!.length,
                              itemBuilder: (ctx, idx) {
                                final isSelected = idx == _currentEpIndex;
                                return TvFocusable(
                                  onTap: () => _switchEpisode(idx),
                                  child: Container(
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? Theme.of(context).colorScheme.primary
                                          : Colors.white12,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      widget.episodes![idx]['title'] ?? '${idx + 1}',
                                      style: TextStyle(
                                        color: isSelected ? Colors.white : Colors.white70,
                                        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                                        fontSize: 12,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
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
                ),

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
    );
  }

  Widget _buildAutoNextEpisodeOverlay() {
    final nextIdx = _currentEpIndex + 1;
    final nextEp = widget.episodes![nextIdx];
    final nextTitle = nextEp['title'] ?? '第${nextIdx + 1}集';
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
    );
  }
}
