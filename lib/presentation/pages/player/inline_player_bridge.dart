import 'package:flutter/foundation.dart';
import '../../../core/player/video_pip_manager.dart';

/// 详情页顶部停靠播放器播放请求描述符
class InlinePlaybackRequest {
  final String sessionKey;
  final String? frameSessionId;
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
  final VideoPipSession? restoredSession;

  const InlinePlaybackRequest({
    required this.sessionKey,
    this.frameSessionId,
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
    this.restoredSession,
  });

  InlinePlaybackRequest copyWithEpisode({
    required String videoUrl,
    String? sourceUrl,
    required String title,
    List<Map<String, String>>? episodes,
    required int initialEpisodeIndex,
    Duration? initialPosition,
  }) {
    return InlinePlaybackRequest(
      sessionKey: sessionKey,
      frameSessionId: frameSessionId,
      videoUrl: videoUrl,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      title: title,
      seriesTitle: seriesTitle,
      ruleTitle: ruleTitle,
      detailUrl: detailUrl,
      detailInlineRule: detailInlineRule,
      detailExtra: detailExtra,
      episodes: episodes ?? this.episodes,
      initialEpisodeIndex: initialEpisodeIndex,
      initialPosition: initialPosition,
    );
  }
}

typedef InlineSwitchEpisodeHandler = void Function(
  int index,
  String url, {
  List<Map<String, String>>? episodes,
  String? title,
  String? sourceUrl,
  Duration? initialPosition,
});

/// 详情页与内嵌顶部播放器之间的轻量控制桥
///
/// 负责在不销毁底层 `Player` 与 `VideoController` 实例的前提下，
/// 从下方详情页选集列表直接触发顶部停靠播放器就地切集、暂停或协商返回按键。
class InlinePlayerBridge {
  InlineSwitchEpisodeHandler? _onSwitchEpisode;
  bool Function()? _onHandleBack;
  VoidCallback? _onPause;

  bool get isAttached => _onSwitchEpisode != null;

  void attach({
    required InlineSwitchEpisodeHandler onSwitchEpisode,
    required bool Function() onHandleBack,
    required VoidCallback onPause,
  }) {
    _onSwitchEpisode = onSwitchEpisode;
    _onHandleBack = onHandleBack;
    _onPause = onPause;
  }

  void detach() {
    _onSwitchEpisode = null;
    _onHandleBack = null;
    _onPause = null;
  }

  void switchEpisode(
    int index,
    String url, {
    List<Map<String, String>>? episodes,
    String? title,
    String? sourceUrl,
    Duration? initialPosition,
  }) {
    _onSwitchEpisode?.call(
      index,
      url,
      episodes: episodes,
      title: title,
      sourceUrl: sourceUrl,
      initialPosition: initialPosition,
    );
  }

  /// 返回 true 表示内嵌播放器内部消化了此次返回（例如关闭了悬浮抽屉）
  bool handleBack() => _onHandleBack?.call() ?? false;

  void pause() => _onPause?.call();
}
