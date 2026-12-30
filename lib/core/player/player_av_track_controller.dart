import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;
import '../kernel/subtitle_transform_bridge.dart';
import '../router/parser/hiker_action_models.dart';

/// 播放器多音轨与内封/外挂字幕控制器（封装 libmpv 轨道管理、外挂加载与字幕样式/时间轴同步）
class PlayerAvTrackController {
  Player? _player;
  VoidCallback? _onChanged;
  final List<StreamSubscription<dynamic>> _subs = [];

  List<AudioTrack> _audioTracks = const [];
  AudioTrack? _activeAudioTrack;
  List<SubtitleTrack> _subtitleTracks = const [];
  SubtitleTrack? _activeSubtitleTrack;
  final List<SubtitleTrack> _externalSubtitleTracks = [];
  final Set<String> _mountedExternalUrls = {};

  double _fontScale = 1.0;
  double _delaySeconds = 0.0;
  bool _subtitlesEnabled = true;

  List<AudioTrack> get audioTracks => _audioTracks;
  AudioTrack? get activeAudioTrack => _activeAudioTrack;
  double get fontScale => _fontScale;
  double get delaySeconds => _delaySeconds;
  bool get subtitlesEnabled => _subtitlesEnabled;

  List<SubtitleTrack> get subtitleTracks {
    final merged = <SubtitleTrack>[..._subtitleTracks];
    for (final ext in _externalSubtitleTracks) {
      final exists = merged.any((t) => t.id == ext.id || (t.uri && t.title != null && t.title == ext.title));
      if (!exists) merged.add(ext);
    }
    return merged;
  }

  SubtitleTrack? get activeSubtitleTrack => _activeSubtitleTrack;

  int get selectableAudioCount => _audioTracks.length;
  int get selectableSubtitleCount => subtitleTracks.length;

  void attach(Player player, VoidCallback onChanged) {
    if (identical(_player, player) && _subs.isNotEmpty) {
      _onChanged = onChanged;
      return;
    }
    disposeSubscriptions();
    _player = player;
    _onChanged = onChanged;
    _syncFromState(player.state.tracks, player.state.track);

    _subs.add(player.stream.tracks.listen((tracks) {
      _syncFromState(tracks, player.state.track);
      _onChanged?.call();
    }));
    _subs.add(player.stream.track.listen((track) {
      _syncFromState(player.state.tracks, track);
      _onChanged?.call();
    }));
    _subs.add(player.stream.subtitle.listen((lines) {
      _syncActiveSubtitleLines(lines, player.state.position.inMilliseconds);
    }));
    SubtitleTransformBridge.instance.attachPlayerTrackCallbacks(
      onInjectTrack: ({required filePath, required title, activate = true}) =>
          mountPluginSubtitleFile(filePath: filePath, title: title, activate: activate),
      onRemoveTrack: removePluginSubtitleByTitle,
      onSelectTrack: selectSubtitleTrackById,
      onListTracks: listSubtitleTracksSnapshot,
      onGetPositionMs: () => player.state.position.inMilliseconds,
    );
  }

  List<Map<String, String>> listSubtitleTracksSnapshot() => [
        for (var i = 0; i < subtitleTracks.length; i++)
          {
            'id': subtitleTracks[i].id,
            'title': formatSubtitleLabel(subtitleTracks[i], i),
            'language': subtitleTracks[i].language ?? '',
          },
      ];

  Future<bool> selectSubtitleTrackById(String trackId) async {
    final clean = trackId.trim();
    if (clean == 'no' || clean == 'off') {
      await disableSubtitles();
      return true;
    }
    final match = subtitleTracks.where((t) => t.id == clean || t.title == clean).firstOrNull;
    if (match == null) return false;
    await selectSubtitleTrack(match);
    return true;
  }

  Future<bool> mountPluginSubtitleFile({
    required String filePath,
    required String title,
    bool activate = true,
  }) async {
    final player = _player;
    if (player == null) return false;
    final file = File(filePath);
    if (!await file.exists()) return false;
    final uriStr = Uri.file(filePath, windows: Platform.isWindows).toString();
    final track = SubtitleTrack.uri(uriStr, title: title);
    _externalSubtitleTracks.removeWhere((t) => t.title == title);
    _externalSubtitleTracks.add(track);
    _mountedExternalUrls.add(uriStr);
    if (activate) {
      _subtitlesEnabled = true;
      _activeSubtitleTrack = track;
      try {
        await player.setSubtitleTrack(track);
      } catch (_) {
        return false;
      }
    }
    if (identical(player, _player)) _onChanged?.call();
    return true;
  }

  Future<void> removePluginSubtitleByTitle(String title) async {
    final player = _player;
    _externalSubtitleTracks.removeWhere((t) => t.title == title);
    if (_activeSubtitleTrack?.title == title && player != null) {
      await disableSubtitles();
    } else if (identical(player, _player)) {
      _onChanged?.call();
    }
  }

  void resetForNewEpisode() {
    _externalSubtitleTracks.clear();
    _mountedExternalUrls.clear();
    _delaySeconds = 0.0;
    SubtitleTransformBridge.instance.updateTrackMetadata(trackId: '');
    SubtitleTransformBridge.instance.updateActiveCue(positionMs: 0, cue: null);
  }

  void _syncActiveSubtitleLines(List<String> lines, int posMs) {
    final text = lines.map((e) => e.trim()).where((e) => e.isNotEmpty).join('\n');
    final safePos = posMs < 0 ? 0 : posMs;
    if (text.isEmpty) {
      SubtitleTransformBridge.instance.updateActiveCue(positionMs: safePos, cue: null);
      return;
    }
    final translated = SubtitleTransformBridge.instance.lookupOverlayCue(safePos)?.translatedText ?? '';
    SubtitleTransformBridge.instance.updateActiveCue(
      positionMs: safePos,
      cue: SubtitleOverlayCue(startMs: safePos, endMs: safePos + 4000, text: text, translatedText: translated),
    );
  }

  void _syncFromState(Tracks tracks, Track active) {
    _audioTracks = tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
    _subtitleTracks = tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no').toList();
    _activeAudioTrack = active.audio;
    _activeSubtitleTrack = active.subtitle;
    _subtitlesEnabled = active.subtitle.id != 'no';
    final sub = active.subtitle;
    final subId = sub.id == 'no' ? '' : sub.id;
    final fmt = sub.title != null && sub.title!.contains('.') ? sub.title!.split('.').last : '';
    SubtitleTransformBridge.instance.updateTrackMetadata(
      trackId: subId,
      language: sub.language ?? '',
      format: fmt,
    );
  }

  static String formatAudioLabel(AudioTrack track, int index) {
    final parts = <String>[];
    final title = (track.title ?? '').trim();
    final lang = _friendlyLang(track.language);
    if (title.isNotEmpty) parts.add(title);
    if (lang.isNotEmpty && !title.toLowerCase().contains(lang.toLowerCase())) {
      parts.add(lang);
    }
    final ch = (track.channels ?? '').trim();
    if (ch.isNotEmpty) parts.add(ch);
    final codec = (track.codec ?? '').trim();
    if (codec.isNotEmpty) parts.add(codec.toUpperCase());
    if (parts.isEmpty) return '音轨 ${index + 1} (${track.id})';
    return parts.join(' · ');
  }

  static String formatSubtitleLabel(SubtitleTrack track, int index) {
    final parts = <String>[];
    final title = (track.title ?? '').trim();
    final lang = _friendlyLang(track.language);
    if (title.isNotEmpty) parts.add(title);
    if (lang.isNotEmpty && !title.toLowerCase().contains(lang.toLowerCase())) {
      parts.add(lang);
    }
    if (track.uri) parts.add('外挂');
    if (parts.isEmpty) return '字幕 ${index + 1} (${track.id})';
    return parts.join(' · ');
  }

  static String _friendlyLang(String? raw) {
    final code = (raw ?? '').trim().toLowerCase();
    if (code.isEmpty || code == 'und' || code == 'unknown') return '';
    const map = {
      'zh': '中文',
      'chi': '中文',
      'zho': '中文',
      'chs': '简体中文',
      'cht': '繁体中文',
      'cmn': '国语',
      'yue': '粤语',
      'en': '英语',
      'eng': '英语',
      'ja': '日语',
      'jpn': '日语',
      'ko': '韩语',
      'kor': '韩语',
      'fr': '法语',
      'de': '德语',
      'es': '西班牙语',
      'ru': '俄语',
    };
    return map[code] ?? code.toUpperCase();
  }

  Future<void> mountRuleSubtitles(List<HikerSubtitleItem> items) async {
    final player = _player;
    if (player == null || items.isEmpty) return;

    SubtitleTrack? firstMounted;
    for (final item in items) {
      final cleanUrl = item.url.trim();
      if (cleanUrl.isEmpty || !_mountedExternalUrls.add(cleanUrl)) continue;
      final track = SubtitleTrack.uri(cleanUrl, title: item.title);
      _externalSubtitleTracks.add(track);
      firstMounted ??= track;
    }
    if (firstMounted != null) {
      _subtitlesEnabled = true;
      try {
        await player.setSubtitleTrack(firstMounted);
      } catch (_) {}
      if (identical(player, _player)) _onChanged?.call();
    }
  }

  Future<String?> pickAndLoadLocalSubtitle({bool Function()? canApply}) async {
    final player = _player;
    if (player == null) return null;

    final result = await FilePicker.pickFiles(
      dialogTitle: '选择本地外挂字幕文件',
      type: FileType.custom,
      allowedExtensions: const ['srt', 'ass', 'ssa', 'vtt', 'sub', 'lrc'],
    );
    if (result == null || result.files.isEmpty) return null;
    final pickedPath = result.files.single.path;
    if (pickedPath == null || pickedPath.trim().isEmpty) return null;

    final file = File(pickedPath);
    if (!await file.exists()) return null;
    if (!identical(player, _player) || canApply?.call() == false) return null;

    final label = p.basename(pickedPath);
    final uriStr = Uri.file(pickedPath, windows: Platform.isWindows).toString();
    final track = SubtitleTrack.uri(uriStr, title: label);
    await player.setSubtitleTrack(track);
    if (!identical(player, _player) || canApply?.call() == false) return null;
    if (_mountedExternalUrls.add(uriStr)) {
      _externalSubtitleTracks.add(track);
    }
    _subtitlesEnabled = true;
    _onChanged?.call();
    return label;
  }

  Future<void> selectAudioTrack(AudioTrack track) async {
    final player = _player;
    if (player == null) return;
    try {
      await player.setAudioTrack(track);
      if (!identical(player, _player)) return;
      _activeAudioTrack = track;
      _onChanged?.call();
    } catch (_) {}
  }

  Future<void> selectSubtitleTrack(SubtitleTrack track) async {
    final player = _player;
    if (player == null) return;
    try {
      await player.setSubtitleTrack(track);
      if (!identical(player, _player)) return;
      _subtitlesEnabled = track.id != 'no';
      _activeSubtitleTrack = track;
      _onChanged?.call();
    } catch (_) {}
  }

  Future<void> disableSubtitles() async {
    await selectSubtitleTrack(SubtitleTrack.no());
  }

  void setFontScale(double scale) {
    _fontScale = scale.clamp(0.7, 1.8);
    _onChanged?.call();
  }

  Future<void> setSubtitleDelay(double seconds) async {
    final clamped = double.parse(seconds.clamp(-15.0, 15.0).toStringAsFixed(1));
    _delaySeconds = clamped;
    final player = _player;
    if (player != null) {
      try {
        final dynamic native = player.platform;
        await native.setProperty('sub-delay', clamped.toStringAsFixed(2));
      } catch (_) {}
    }
    _onChanged?.call();
  }

  SubtitleViewConfiguration buildSubtitleViewConfig() {
    return SubtitleViewConfiguration(
      visible: _subtitlesEnabled,
      style: TextStyle(
        height: 1.38,
        fontSize: (34.0 * _fontScale).clamp(20.0, 64.0),
        letterSpacing: 0.2,
        wordSpacing: 1.0,
        color: Colors.white,
        fontWeight: FontWeight.w600,
        backgroundColor: Colors.black.withAlpha(90),
        shadows: const [
          Shadow(offset: Offset(0, 1.5), blurRadius: 4.0, color: Colors.black),
          Shadow(offset: Offset(1, 0), blurRadius: 2.0, color: Colors.black87),
        ],
      ),
      textAlign: TextAlign.center,
      padding: const EdgeInsets.fromLTRB(20.0, 0.0, 20.0, 26.0),
    );
  }

  void disposeSubscriptions() {
    SubtitleTransformBridge.instance.detachPlayerTrackCallbacks();
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    _player = null;
    _onChanged = null;
  }
}
