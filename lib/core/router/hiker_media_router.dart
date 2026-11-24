import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/models/rule.dart';
import '../../presentation/pages/audio_stage_page.dart';
import '../player/audio_service.dart';
import '../player/models/audio_metadata_cleaner.dart';
import 'hiker_action_parser.dart';

class HikerMediaRouter {
  static bool prefersAudio(HikerRule? rule) =>
      rule != null &&
      RegExp(r'audio|music|radio|audiobook|听书|有声|音乐|电台|播客',
              caseSensitive: false)
          .hasMatch('${rule.type} ${rule.colType} ${rule.title}');

  static void open(
    BuildContext context,
    HikerNavigation media, {
    required String title,
    String? coverUrl,
    String? ruleTitle,
    String? detailUrl,
    void Function(String url, String title)? onVideo,
  }) {
    if (!context.mounted) return;
    if (media.kind == HikerNavKind.audio) {
      openAudio(
        context,
        AudioTrack(
          id: media.url,
          title: AudioMetadataCleaner.cleanTitle(title, fallbackTitle: ruleTitle),
          artist: AudioMetadataCleaner.cleanArtist(ruleTitle, fallbackArtist: '音频'),
          url: media.url,
          coverUrl: coverUrl,
          ruleTitle: ruleTitle,
          detailUrl: detailUrl,
        ),
      );
    } else if (onVideo != null) {
      onVideo(media.url, title);
    } else {
      Navigator.of(context).pushNamed('/player', arguments: {
        'videoUrl': media.url,
        'title': title,
        'ruleTitle': ruleTitle,
        'detailUrl': detailUrl,
      });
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

  static HikerNavigation classifyDetected(String url, {HikerRule? rule}) =>
      HikerActionParser.parseMediaNavigation(url,
          preferAudio: prefersAudio(rule)) ??
      HikerNavigation(kind: HikerNavKind.video, url: url);

  static void openAudio(BuildContext context, AudioTrack track,
      {List<AudioTrack>? playlist}) {
    AudioService.instance.isStageOpen = true;
    unawaited(AudioService.instance.playTrack(track, playlist: playlist));
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => const AudioStagePage(),
      fullscreenDialog: true,
      settings: const RouteSettings(name: '/audio_stage'),
    )).whenComplete(() {
      AudioService.instance.isStageOpen = false;
    });
  }
}
