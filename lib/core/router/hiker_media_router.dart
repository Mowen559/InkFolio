import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/models/rule.dart';
import '../../presentation/pages/audio_stage_page.dart';
import '../kernel/contribution_models.dart';
import '../kernel/contribution_registry.dart';
import '../kernel/hiker_adapter.dart';
import '../player/audio_service.dart';
import '../player/models/audio_metadata_cleaner.dart';
import '../player/player_launch_guard.dart';
import 'hiker_action_parser.dart';

class HikerMediaRouter {
  static int _lastOpenTimestamp = 0;
  static String? _lastOpenUrl;

  static bool prefersAudio(HikerRule? rule) =>
      rule != null &&
      RegExp(r'audio|music|radio|fm|audiobook|听书|有声|音乐|电台|播客|广播|酷炫',
              caseSensitive: false)
          .hasMatch('${rule.type} ${rule.colType} ${rule.title}');

  static void open(
    BuildContext context,
    HikerNavigation media, {
    required String title,
    String? coverUrl,
    String? ruleTitle,
    HikerRule? rule,
    String? detailUrl,
    String? sourceUrl,
    Map<String, dynamic>? pageParams,
    void Function(String url, String title)? onVideo,
  }) {
    if (!context.mounted) return;

    // 关键防抖互斥门禁：拦截 600ms 窗口内的并发重复起播请求，彻底消除多次弹窗
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastOpenTimestamp < 600 && (_lastOpenUrl == media.url || _lastOpenUrl != null && now - _lastOpenTimestamp < 350)) {
      debugPrint('[HikerMediaRouter] 拦截短时间重复并发起播: ${media.url}');
      return;
    }
    _lastOpenTimestamp = now;
    _lastOpenUrl = media.url;

    final effectiveRuleTitle = ruleTitle ?? rule?.title;
    final isAudioPref = media.kind == HikerNavKind.audio ||
        prefersAudio(rule ?? HikerRule(id: '', title: effectiveRuleTitle ?? '', url: ''));

    final openCtx = ViewerOpenContext(
      uri: media.url,
      title: title,
      kind: isAudioPref ? ViewerKind.audio : ViewerKind.video,
      ext: ViewerOpenContext.extractExtension(media.url),
      coverUrl: coverUrl,
      ruleTitle: effectiveRuleTitle,
      detailUrl: detailUrl,
      sourceUrl: sourceUrl,
      extra: pageParams ?? const {},
    );
    final extOverride = HikerAdapter.resolveExternalOverride(ContributionRegistry.instance, openCtx);
    if (extOverride != null) {
      unawaited(ContributionRegistry.instance.viewers.dispatch(openCtx, overrideViewerId: extOverride.id));
      return;
    }

    if (isAudioPref) {
      openAudio(
        context,
        AudioTrack(
          id: (sourceUrl != null && sourceUrl.trim().isNotEmpty) ? sourceUrl : media.url,
          title: AudioMetadataCleaner.cleanTitle(title, fallbackTitle: effectiveRuleTitle),
          artist: AudioMetadataCleaner.cleanArtist(effectiveRuleTitle, fallbackArtist: '音频'),
          url: media.url,
          coverUrl: coverUrl,
          ruleTitle: effectiveRuleTitle,
          detailUrl: detailUrl,
          sourceUrl: sourceUrl,
          rule: rule,
          pageParams: pageParams,
        ),
      );
    } else if (onVideo != null) {
      onVideo(media.url, title);
    } else {
      PlayerLaunchGuard.pushNamedVideoPlayer(
        context,
        arguments: {
          'videoUrl': media.url,
          'title': title,
          'ruleTitle': effectiveRuleTitle,
          'detailUrl': detailUrl,
          if (sourceUrl != null && sourceUrl.trim().isNotEmpty) 'sourceUrl': sourceUrl,
        },
      );
    }
  }

  static void openDetected(
    BuildContext context,
    String url, {
    required String title,
    HikerRule? rule,
    String? detailUrl,
    void Function(String url, String title)? onVideo,
  }) {
    final media = classifyDetected(url, rule: rule);
    open(context, media,
        title: title,
        ruleTitle: rule?.title,
        detailUrl: detailUrl,
        onVideo: onVideo);
  }

  static HikerNavigation classifyDetected(String url, {HikerRule? rule}) {
    final parsed = HikerActionParser.parseMediaNavigation(
      url,
      preferAudio: prefersAudio(rule),
    );
    if (parsed != null) return parsed;
    if (prefersAudio(rule)) {
      return HikerNavigation(kind: HikerNavKind.audio, url: url);
    }
    return HikerNavigation(kind: HikerNavKind.video, url: url);
  }

  static void openAudio(
    BuildContext context,
    AudioTrack track, {
    List<AudioTrack>? playlist,
    Duration? initialPosition,
  }) {
    unawaited(openAudioWithNavigator(
      Navigator.of(context),
      track,
      playlist: playlist,
      initialPosition: initialPosition,
    ));
  }

  static Future<void> openAudioWithNavigator(
    NavigatorState navigator,
    AudioTrack track, {
    List<AudioTrack>? playlist,
    Duration? initialPosition,
  }) async {
    final skipSameTrack = PlayerLaunchGuard.shouldSkipDuplicateAudioTrack(track.url, track.title);
    if (AudioService.instance.isStageOpen || PlayerLaunchGuard.activeAudioStageCount > 0) {
      // 舞台已开启时就地切歌，不再重复 push 新的 AudioStagePage 路由；拦截 1.2s 内同曲重复触发
      if (!skipSameTrack) {
        unawaited(AudioService.instance.playTrack(
          track,
          playlist: playlist,
          initialPosition: initialPosition,
        ));
      }
      return;
    }
    unawaited(AudioService.instance.playTrack(
      track,
      playlist: playlist,
      initialPosition: initialPosition,
    ));
    await PlayerLaunchGuard.pushAudioStageIfClosed(
      navigator,
      () => MaterialPageRoute(
        builder: (_) => const AudioStagePage(),
        fullscreenDialog: true,
        settings: const RouteSettings(name: '/audio_stage'),
      ),
    );
  }
}
