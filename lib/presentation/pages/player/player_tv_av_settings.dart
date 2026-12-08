import 'package:flutter/material.dart';
import '../../../core/player/player_av_track_controller.dart';
import 'player_tv_settings.dart';
import 'tv_settings_models.dart';

Future<void> showTvAvSettings(BuildContext context, PlayerAvTrackController controller,
  void Function(String, IconData) onShowOsd, {bool Function()? canApply}) => showTvSettings(context, title: '音轨与字幕', canApply: canApply, groups: [
    TvSettingGroup('音轨', [
      TvSettingEntry(id: 'av-audio', title: '音轨选择', value: () => controller.activeAudioTrack?.title ?? '默认音轨',
        hint: controller.audioTracks.isEmpty ? '当前片源未提供可切换的音轨' : '确认选择音轨',
        isEnabled: () => controller.audioTracks.isNotEmpty,
        onActivate: () => showTvChoices<String>(context, canApply: canApply, title: '音轨', current: () => controller.activeAudioTrack?.id ?? '',
          options: [for (var i=0; i<controller.audioTracks.length; i++)
            (PlayerAvTrackController.formatAudioLabel(controller.audioTracks[i],i),controller.audioTracks[i].id)],
          onSelect: (id) async { await controller.selectAudioTrack(controller.audioTracks.firstWhere((t) => t.id == id)); })),
    ]),
    TvSettingGroup('字幕', [
      TvSettingEntry(id: 'av-subtitles', title: '字幕选择', value: () => controller.subtitlesEnabled ? controller.activeSubtitleTrack?.title ?? '默认' : '关闭',
        onActivate: () => showTvChoices<String>(context, canApply: canApply, title: '字幕', current: () => controller.subtitlesEnabled ? controller.activeSubtitleTrack?.id ?? 'no' : 'no',
          options: [('关闭字幕','no'),for (var i=0; i<controller.subtitleTracks.length; i++)
            (PlayerAvTrackController.formatSubtitleLabel(controller.subtitleTracks[i],i),controller.subtitleTracks[i].id)],
          onSelect: (id) async { if (id == 'no') { await controller.disableSubtitles(); }
            else { await controller.selectSubtitleTrack(controller.subtitleTracks.firstWhere((t) => t.id == id)); } })),
      TvSettingEntry(id: 'av-import', title: '导入本地字幕', hint: '支持 .srt / .ass / .vtt', onActivate: () async {
        final name = await controller.pickAndLoadLocalSubtitle(canApply: canApply); if (name != null) onShowOsd('已加载外挂字幕：$name', Icons.closed_caption);
      }),
      TvSettingEntry(id: 'av-font', title: '字幕字号', value: () => '${(controller.fontScale*100).round()}%', hint: '左右调节，每次 10%',
        onStep: (step) => controller.setFontScale((controller.fontScale + step*.1).clamp(.7,1.6))),
      TvSettingEntry(id: 'av-delay', title: '字幕时间轴偏移', value: () => '${(controller.delaySeconds*1000).round()}ms', hint: '左右调节，每次 50ms',
        onStep: (step) => controller.setSubtitleDelay((controller.delaySeconds + step*.05).clamp(-10,10))),
    ]),
  ]);
