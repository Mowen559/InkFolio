import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// 中立字幕时间轴条目（供翻译 / ASR / 双语字幕插件统一提交，绝不含媒体直链或 Cookie）
class SubtitleOverlayCue {
  final String? id;
  final int startMs;
  final int endMs;
  final String text;
  final String translatedText;

  const SubtitleOverlayCue({
    this.id,
    required this.startMs,
    required this.endMs,
    required this.text,
    required this.translatedText,
  });

  Map<String, dynamic> toJson() => {
        if (id != null && id!.isNotEmpty) 'id': id,
        'startMs': startMs,
        'endMs': endMs,
        'text': text,
        'translatedText': translatedText,
      };
}

/// 中立可插拔字幕变换与双语/AI 字幕桥接中枢（`subtitle.*`）。
/// 宿主不内置任何 LLM Key、第三方翻译端点或解码器私有 PCM Hook；
/// 外挂翻译、内挂实时翻译或本地 Whisper sidecar 均通过统一契约投递结果。
class SubtitleTransformBridge extends ChangeNotifier {
  SubtitleTransformBridge._();
  static final SubtitleTransformBridge instance = SubtitleTransformBridge._();

  static const int maxCuesPerBatch = 500;
  static const int maxCueTextLength = 1024;

  String _trackId = '';
  String _language = '';
  String _format = '';
  int _positionMs = 0;
  SubtitleOverlayCue? _activeCue;
  List<SubtitleOverlayCue> _overlayCues = const [];
  String? _lastProviderId;
  String? _activePluginTrackTitle;
  String? _activePluginTrackFilePath;
  Future<bool> Function({required String filePath, required String title, bool activate})?
      _trackInjector;
  Future<void> Function(String title)? _trackRemover;
  Future<bool> Function(String trackId)? _trackSelector;
  List<Map<String, String>> Function()? _trackListProvider;
  int Function()? _positionProvider;

  String get trackId => _trackId;
  String get language => _language;
  String get format => _format;
  int get positionMs => _positionProvider?.call() ?? _positionMs;
  SubtitleOverlayCue? get activeCue => _activeCue;
  List<SubtitleOverlayCue> get overlayCues => List.unmodifiable(_overlayCues);
  String? get lastProviderId => _lastProviderId;
  String? get activePluginTrackTitle => _activePluginTrackTitle;

  /// 由活跃的 `PlayerAvTrackController` 挂载原生字幕轨注入回调（复用播放器原装字幕渲染层）
  void attachPlayerTrackCallbacks({
    required Future<bool> Function({required String filePath, required String title, bool activate})
        onInjectTrack,
    required Future<void> Function(String title) onRemoveTrack,
    required Future<bool> Function(String trackId) onSelectTrack,
    required List<Map<String, String>> Function() onListTracks,
    int Function()? onGetPositionMs,
  }) {
    _trackInjector = onInjectTrack;
    _trackRemover = onRemoveTrack;
    _trackSelector = onSelectTrack;
    _trackListProvider = onListTracks;
    _positionProvider = onGetPositionMs;
  }

  void detachPlayerTrackCallbacks() {
    _trackInjector = null;
    _trackRemover = null;
    _trackSelector = null;
    _trackListProvider = null;
    _positionProvider = null;
  }

  static String _formatSrtTime(int ms) {
    final safe = ms < 0 ? 0 : ms;
    final h = (safe ~/ 3600000).toString().padLeft(2, '0');
    final m = ((safe % 3600000) ~/ 60000).toString().padLeft(2, '0');
    final s = ((safe % 60000) ~/ 1000).toString().padLeft(2, '0');
    final rem = (safe % 1000).toString().padLeft(3, '0');
    return '$h:$m:$s,$rem';
  }

  /// 将结构化双语/翻译条目序列化为标准 `.srt` 文本，供播放器原装字幕轨直接渲染与切换
  static String formatCuesAsSrt(List<SubtitleOverlayCue> cues) {
    final buf = StringBuffer();
    for (var i = 0; i < cues.length; i++) {
      final c = cues[i];
      buf.writeln('${i + 1}');
      buf.writeln('${_formatSrtTime(c.startMs)} --> ${_formatSrtTime(c.endMs)}');
      if (c.text.isNotEmpty) buf.writeln(c.text);
      if (c.translatedText.isNotEmpty) buf.writeln(c.translatedText);
      buf.writeln();
    }
    return buf.toString();
  }

  /// 更新宿主当前字幕轨元数据（只接收脱敏元数据，严禁传入播放 URL 或请求头）
  void updateTrackMetadata({
    required String trackId,
    String language = '',
    String format = '',
  }) {
    _trackId = trackId.trim();
    _language = language.trim();
    _format = format.trim().toLowerCase();
    notifyListeners();
  }

  /// 更新当前播放时间轴与活跃原始字幕句
  void updateActiveCue({
    required int positionMs,
    SubtitleOverlayCue? cue,
  }) {
    _positionMs = positionMs < 0 ? 0 : positionMs;
    _activeCue = cue;
    notifyListeners();
  }

  /// 按播放毫秒位置查询命中的插件覆盖/双语字幕（二分查找）
  SubtitleOverlayCue? lookupOverlayCue(int posMs) {
    if (_overlayCues.isEmpty) return null;
    int low = 0;
    int high = _overlayCues.length - 1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      final c = _overlayCues[mid];
      if (posMs < c.startMs) {
        high = mid - 1;
      } else if (posMs > c.endMs) {
        low = mid + 1;
      } else {
        return c;
      }
    }
    return null;
  }

  /// 构造给插件的纯净只读状态快照（绝不含 videoUrl / headers / cookie）
  Map<String, dynamic> buildStateSnapshot() => {
        'trackId': _trackId,
        'language': _language,
        'format': _format,
        'positionMs': positionMs,
        'hasSoftSubtitleTrack': (_trackListProvider?.call().isNotEmpty ?? false),
        'activeCue': _activeCue?.toJson(),
        'cueCount': _overlayCues.length,
        'hasOverrides': _overlayCues.isNotEmpty,
        'tracks': _trackListProvider?.call() ?? const <Map<String, String>>[],
        if (_activePluginTrackTitle != null) 'activePluginTrackTitle': _activePluginTrackTitle,
        if (_lastProviderId != null) 'providerId': _lastProviderId,
      };

  /// 处理 `BridgeNamespaceRegistry` 路由来的 `subtitle.*` 请求（权限已在外层 fail-closed 拦截）
  Future<Map<String, dynamic>> dispatchBridgeAction(
    String action,
    Map<String, dynamic> payload, {
    required String providerId,
  }) async {
    switch (action) {
      case 'getState':
        return {'ok': true, 'data': buildStateSnapshot()};
      case 'listTracks':
        return {'ok': true, 'data': {'tracks': _trackListProvider?.call() ?? const []}};
      case 'selectTrack':
        final tid = '${payload['trackId'] ?? ''}'.trim();
        if (tid.isEmpty) return {'ok': false, 'message': '缺少 trackId'};
        final selector = _trackSelector;
        if (selector == null) return {'ok': false, 'message': '当前没有活跃播放器会话'};
        final ok = await selector(tid);
        return ok
            ? {'ok': true, 'data': {'trackId': tid}}
            : {'ok': false, 'message': '未找到目标字幕轨: $tid'};
      case 'injectTrack':
        return _handleInjectRawTrack(payload, providerId: providerId);
      case 'submitTranslation':
        return _handleSubmitTranslation(payload, providerId: providerId);
      case 'clear':
        await _clearPluginTrack();
        _overlayCues = const [];
        _lastProviderId = null;
        notifyListeners();
        return {'ok': true, 'data': {'cleared': true}};
      default:
        return {'ok': false, 'message': '未知 subtitle 动作: $action'};
    }
  }

  Future<Map<String, dynamic>> _handleInjectRawTrack(
    Map<String, dynamic> payload, {
    required String providerId,
  }) async {
    final content = '${payload['content'] ?? ''}';
    if (content.trim().isEmpty) return {'ok': false, 'message': 'content 不能为空'};
    if (content.length > 2 * 1024 * 1024) return {'ok': false, 'message': '字幕内容超过 2MB 上限'};
    final rawFmt = '${payload['format'] ?? 'srt'}'.trim().toLowerCase().replaceAll('.', '');
    final ext = const {'srt', 'vtt', 'ass', 'ssa'}.contains(rawFmt) ? rawFmt : 'srt';
    final title = _clampText('${payload['title'] ?? '插件字幕'}');
    final activate = payload['activate'] != false;
    final injected = await _writeAndInjectTrack(
      content: content,
      ext: ext,
      title: title.isEmpty ? '插件字幕' : title,
      providerId: providerId,
      activate: activate,
    );
    return {
      'ok': true,
      'data': {'title': title, 'format': ext, 'injectedToPlayer': injected, 'providerId': providerId},
    };
  }

  Future<Map<String, dynamic>> _handleSubmitTranslation(
    Map<String, dynamic> payload, {
    required String providerId,
  }) async {
    final rawList = payload['cues'];
    if (rawList is! List || rawList.isEmpty) {
      return {'ok': false, 'message': 'cues 必须为非空数组'};
    }
    if (rawList.length > maxCuesPerBatch) {
      return {'ok': false, 'message': '单次提交 cues 不得超过 $maxCuesPerBatch 条'};
    }
    final parsed = <SubtitleOverlayCue>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final startMs = int.tryParse('${m['startMs'] ?? -1}') ?? -1;
      final endMs = int.tryParse('${m['endMs'] ?? -1}') ?? -1;
      final text = _clampText('${m['text'] ?? ''}');
      final translated = _clampText('${m['translatedText'] ?? m['translated'] ?? ''}');
      if (startMs < 0 || endMs <= startMs) continue;
      if (text.isEmpty && translated.isEmpty) continue;
      parsed.add(SubtitleOverlayCue(
        id: m['id']?.toString().trim(),
        startMs: startMs,
        endMs: endMs,
        text: text,
        translatedText: translated,
      ));
    }
    if (parsed.isEmpty) {
      return {'ok': false, 'message': '未包含合法时间轴的字幕条目'};
    }
    parsed.sort((a, b) => a.startMs.compareTo(b.startMs));
    _overlayCues = parsed;
    _lastProviderId = providerId;
    final title = _clampText('${payload['title'] ?? '插件双语字幕'}');
    final activate = payload['activate'] != false;
    final injected = await _writeAndInjectTrack(
      content: formatCuesAsSrt(parsed),
      ext: 'srt',
      title: title.isEmpty ? '插件双语字幕' : title,
      providerId: providerId,
      activate: activate,
    );
    notifyListeners();
    return {
      'ok': true,
      'data': {
        'accepted': parsed.length,
        'providerId': providerId,
        'title': title,
        'injectedToPlayer': injected,
      },
    };
  }

  Future<bool> _writeAndInjectTrack({
    required String content,
    required String ext,
    required String title,
    required String providerId,
    required bool activate,
  }) async {
    final safeId = providerId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final dir = Directory(p.join(Directory.systemTemp.path, 'mohai_plugin_subtitles'));
    await dir.create(recursive: true);
    final filePath = p.join(dir.path, '${safeId}_${DateTime.now().millisecondsSinceEpoch}.$ext');
    await File(filePath).writeAsString(content, flush: true);
    await _clearPluginTrack();
    _activePluginTrackFilePath = filePath;
    _activePluginTrackTitle = title;
    final injector = _trackInjector;
    if (injector == null) return false;
    return injector(filePath: filePath, title: title, activate: activate);
  }

  Future<void> _clearPluginTrack() async {
    final prevTitle = _activePluginTrackTitle;
    final prevFile = _activePluginTrackFilePath;
    _activePluginTrackTitle = null;
    _activePluginTrackFilePath = null;
    if (prevTitle != null && _trackRemover != null) {
      await _trackRemover!(prevTitle);
    }
    if (prevFile != null) {
      try {
        final f = File(prevFile);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  String _clampText(String raw) {
    final clean = raw.trim();
    if (clean.length <= maxCueTextLength) return clean;
    return clean.substring(0, maxCueTextLength);
  }

  @visibleForTesting
  void resetForTest() {
    _trackId = '';
    _language = '';
    _format = '';
    _positionMs = 0;
    _activeCue = null;
    _overlayCues = const [];
    _lastProviderId = null;
    _activePluginTrackTitle = null;
    _activePluginTrackFilePath = null;
    detachPlayerTrackCallbacks();
  }
}
