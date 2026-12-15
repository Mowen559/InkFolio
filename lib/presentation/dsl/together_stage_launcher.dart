import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/together/together_playback_coordinator.dart';
import '../pages/audio_stage_page.dart';
import '../pages/player_page.dart';

/// 注册全局「一起听 · 一起看」跨端音视频舞台拉起入口，避免核心层反向依赖 UI 页面。
void registerTogetherStageLaunchers(GlobalKey<NavigatorState> navigatorKey) {
  final coordinator = TogetherPlaybackCoordinator.instance;
  coordinator.onOpenVideoStage = (media, initialPos) {
    final nav = navigatorKey.currentState;
    final url = media.playUrl?.trim() ?? '';
    if (nav == null || url.isEmpty) return;
    final playableUrl = media.headers.isEmpty ? url : '$url;${jsonEncode(media.headers)}';
    nav.push(
      MaterialPageRoute(
        builder: (_) => PlayerPage(
          title: media.title,
          videoUrl: playableUrl,
          sourceUrl: url,
          seriesTitle: media.seriesTitle,
          ruleTitle: media.ruleTitle ?? '一起看',
          initialPosition: initialPos > Duration.zero ? initialPos : null,
        ),
      ),
    );
  };
  coordinator.onOpenAudioStage = () {
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    nav.push(MaterialPageRoute(builder: (_) => const AudioStagePage()));
  };
  coordinator.ensureStarted();
}
