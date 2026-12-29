import 'dart:async';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/player/m3u8_quality_service.dart';
import '../../../core/player/player_config.dart';
import '../../../core/player/player_tv_sync_helper.dart';
import '../../../core/player/player_skip_intro_outro.dart';
import '../../../core/kernel/contribution_registry.dart';
import '../../../core/together/together_room_service.dart';
import '../../kernel/kernel_slot_action_runner.dart';
import 'tv_settings_models.dart';
import 'player_video_fit_helper.dart';

Future<void> showTvChoices<T>(BuildContext context,
        {required String title,
        required List<(String, T)> options,
        required T Function() current,
        required FutureOr<void> Function(T) onSelect,
        bool Function()? canApply,
        bool Function(T, T)? equals}) =>
    showTvSettings(context, title: title, focusSelected: true, closeOnActivate: true, canApply: canApply, groups: [
      TvSettingGroup(title, [
        for (var i = 0; i < options.length; i++)
          TvSettingEntry(
              id: 'choice-$i',
              title: options[i].$1,
              isSelected: () => equals?.call(current(), options[i].$2) ?? current() == options[i].$2,
              onActivate: () => onSelect(options[i].$2)),
      ])
    ]);

Future<void> showTvPlayerSettings(
    {required BuildContext context,
    required List<M3u8Track> m3u8Tracks,
    required M3u8Track? currentTrack,
    required double playbackRate,
    required BoxFit fitMode,
    required bool systemPipSupported,
    required bool danmakuEnabled,
    TvSettingsMemory? memory,
    bool Function()? canApply,
    Future<void> Function(M3u8Track)? onSelectTrackAsync,
    VoidCallback? onOpenAvTracks,
    VoidCallback? onOpenPictureEq,
    VoidCallback? onOpenSleepTimer,
    VoidCallback? onToggleDanmaku,
    required VoidCallback onOpenDownload,
    required ValueChanged<M3u8Track> onSelectTrack,
    required ValueChanged<double> onSelectPlaybackRate,
    required ValueChanged<BoxFit> onSelectFitMode,
    required VoidCallback onOpenDanmakuSettings,
    required VoidCallback onEnterInAppPip,
    required VoidCallback onEnterSystemPip,
    String? seriesName,
    SeriesSkipRule? skipRule,
    Duration currentPosition = Duration.zero,
    Duration totalDuration = Duration.zero,
    ValueChanged<SeriesSkipRule?>? onSkipRuleChanged,
    Player? player,
    ValueChanged<String>? onSyncHint,
    Future<void> Function(String mode)? onHwdecChanged}) {
  var rate = playbackRate, fit = fitMode, track = currentTrack, danmaku = danmakuEnabled;
  var intro = skipRule?.introSeconds ?? 0, outro = skipRule?.outroSeconds ?? 0;
  var autoSkip = skipRule?.autoSkipIntro ?? true;
  var delay = AppSettings.instance.playerAudioDelayMs;
  var hwdec = AppSettings.instance.tvHwdecMode;
  void emitSkip() => onSkipRuleChanged?.call(intro == 0 && outro == 0
      ? null
      : SeriesSkipRule(
          seriesKey: skipRule?.seriesKey ?? '',
          seriesName: seriesName ?? '当前影片',
          introSeconds: intro > 0 ? intro : null,
          outroSeconds: outro > 0 ? outro : null,
          autoSkipIntro: autoSkip,
          autoSkipOutro: autoSkip,
          updatedAt: DateTime.now().millisecondsSinceEpoch));
  void leave(VoidCallback action) {
    Navigator.of(context).pop();
    action();
  }

  final moreSlots = ContributionRegistry.instance.extensions.resolveSlot(
    'player.moreMenu',
    evalContext: {'mediaType': 'video', 'room': TogetherRoomService.instance.toSnapshotMap()},
  );

  return showTvSettings(context, title: '播放设置', canApply: canApply, memory: memory, groups: [
    TvSettingGroup('播放', [
      TvSettingEntry(
          id: 'setting-speed',
          title: '播放倍速',
          value: () => '$rate×',
          hint: '确认选择播放速度',
          onActivate: () => showTvChoices<double>(context,
              canApply: canApply,
              title: '播放倍速',
              current: () => rate,
              options: [
                for (final r in [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]) ('$r×', r)
              ],
              onSelect: (next) {
                onSelectPlaybackRate(next);
                rate = next;
              })),
      TvSettingEntry(
          id: 'setting-fit',
          title: '画面比例',
          value: () => PlayerVideoFitHelper.labelOf(fit),
          onActivate: () => showTvChoices<BoxFit>(context,
              canApply: canApply,
              title: '画面比例',
              current: () => fit,
              options: [
                for (final opt in PlayerVideoFitHelper.options) (opt.label, opt.fit)
              ],
              onSelect: (next) {
                onSelectFitMode(next);
                fit = next;
              })),
      TvSettingEntry(
          id: 'setting-quality',
          title: '清晰度',
          value: () => track?.label ?? '默认',
          hint: m3u8Tracks.isEmpty ? '当前资源未提供可切换的清晰度' : '确认选择清晰度',
          isEnabled: () => m3u8Tracks.isNotEmpty,
          onActivate: () => showTvChoices<M3u8Track?>(context,
              canApply: canApply,
              equals: PlayerTrackQualityEnricher.isSameTrackUrl,
              title: '清晰度',
              current: () => track,
              options: [for (final t in m3u8Tracks) (t.label, t)],
              onSelect: (next) async {
                if (next != null) {
                  if (onSelectTrackAsync != null) {
                    await onSelectTrackAsync(next);
                  } else {
                    onSelectTrack(next);
                  }
                  track = next;
                }
              })),
    ]),
    TvSettingGroup('声音与字幕', [
      TvSettingEntry(
          id: 'setting-av',
          title: '音轨与字幕',
          hint: onOpenAvTracks == null ? '当前不可用' : '确认选择音轨、字幕或导入本地字幕',
          onActivate: onOpenAvTracks),
      TvSettingEntry(
          id: 'setting-sync',
          title: '音画同步',
          value: () => '${delay}ms',
          hint: player == null ? '当前不可用' : '左右调节，每次 50ms',
          isEnabled: () => player != null,
          onStep: (step) async {
            final next = (delay + step * 50).clamp(-2000, 2000);
            if (next == delay) return;
            await applyAudioDelayAndHwdec(player!, audioDelaySeconds: next / 1000);
            delay = next;
            await AppSettings.instance.setPlayerAudioDelayMs(next);
            onSyncHint?.call('音画同步：${next}ms');
          }),
    ]),
    TvSettingGroup('弹幕', [
      TvSettingEntry(
          id: 'setting-danmaku-toggle',
          title: '显示弹幕',
          value: () => danmaku ? '开启' : '关闭',
          hint: '按确认切换',
          onActivate: onToggleDanmaku == null
              ? null
              : () {
                  onToggleDanmaku();
                  danmaku = !danmaku;
                }),
      TvSettingEntry(
          id: 'setting-danmaku-detail', title: '弹幕偏好与匹配', hint: '字号、透明度和弹幕源', onActivate: onOpenDanmakuSettings),
    ]),
    TvSettingGroup('画面', [
      TvSettingEntry(id: 'setting-picture', title: '画面均衡与增强', hint: '亮度、对比度、饱和度与画质增强', onActivate: onOpenPictureEq),
      TvSettingEntry(
          id: 'setting-hwdec',
          title: '解码模式',
          value: () => PlayerTvSyncHelper.decodeModeLabel(hwdec, isTv: true),
          isEnabled: () => player != null,
          hint: player == null ? '当前不可用' : '确认选择解码模式',
          onActivate: () => showTvChoices<String>(context,
              canApply: canApply,
              title: '解码模式',
              current: () => hwdec,
              options: [for (final opt in PlayerTvSyncHelper.buildHwdecOptions(isTv: true)) (opt.label, opt.mode)],
              onSelect: (next) async {
                await applyAudioDelayAndHwdec(player!, hwdecMode: next, isTv: true);
                hwdec = next;
                await AppSettings.instance.setTvHwdecMode(next);
                await onHwdecChanged?.call(next);
              })),
    ]),
    TvSettingGroup('更多', [
      TvSettingEntry(
          id: 'setting-intro',
          title: '跳过片头',
          value: () => '$intro 秒',
          hint: '左右调节，每次 5 秒',
          isEnabled: () => onSkipRuleChanged != null,
          onStep: (step) {
            intro = (intro + step * 5).clamp(0, 600);
            emitSkip();
          }),
      TvSettingEntry(
          id: 'setting-outro',
          title: '跳过片尾',
          value: () => '$outro 秒',
          hint: '左右调节，每次 5 秒',
          isEnabled: () => onSkipRuleChanged != null,
          onStep: (step) {
            outro = (outro + step * 5).clamp(0, 600);
            emitSkip();
          }),
      TvSettingEntry(
          id: 'setting-auto-skip',
          title: '自动跳过片头片尾',
          value: () => autoSkip ? '开启' : '关闭',
          isEnabled: () => onSkipRuleChanged != null,
          onActivate: () {
            autoSkip = !autoSkip;
            emitSkip();
          }),
      TvSettingEntry(
          id: 'setting-intro-current',
          title: '当前位置设为片头',
          value: () => '${currentPosition.inSeconds} 秒',
          isEnabled: () => onSkipRuleChanged != null && currentPosition.inSeconds > 0,
          onActivate: () {
            intro = currentPosition.inSeconds.clamp(1, 600);
            emitSkip();
          }),
      TvSettingEntry(
          id: 'setting-outro-current',
          title: '剩余时间设为片尾',
          value: () => '${(totalDuration - currentPosition).inSeconds} 秒',
          isEnabled: () =>
              onSkipRuleChanged != null &&
              totalDuration.inSeconds > 15 &&
              (totalDuration - currentPosition).inSeconds >= 3 &&
              (totalDuration - currentPosition).inSeconds <= 600,
          onActivate: () {
            outro = (totalDuration - currentPosition).inSeconds.clamp(3, 600);
            emitSkip();
          }),
      TvSettingEntry(
          id: 'setting-clear-intro',
          title: '清除片头记忆',
          value: () => intro > 0 ? '$intro 秒' : '未设置',
          isEnabled: () => onSkipRuleChanged != null && intro > 0,
          onActivate: () {
            intro = 0;
            emitSkip();
          }),
      TvSettingEntry(
          id: 'setting-clear-outro',
          title: '清除片尾记忆',
          value: () => outro > 0 ? '$outro 秒' : '未设置',
          isEnabled: () => onSkipRuleChanged != null && outro > 0,
          onActivate: () {
            outro = 0;
            emitSkip();
          }),
      TvSettingEntry(
          id: 'setting-clear-skip',
          title: '清除片头片尾记忆',
          isEnabled: () => onSkipRuleChanged != null && (intro > 0 || outro > 0),
          onActivate: () {
            intro = 0;
            outro = 0;
            emitSkip();
          }),
      TvSettingEntry(id: 'setting-controls-position', title: '底部控制栏位置',
        value: () => AppSettings.instance.centerPlayerBottomControls ? '居中' : '偏左',
        onActivate: () => AppSettings.instance.setCenterPlayerBottomControls(!AppSettings.instance.centerPlayerBottomControls)),
      TvSettingEntry(id: 'setting-sleep', title: '定时关闭', onActivate: onOpenSleepTimer),
      TvSettingEntry(id: 'setting-download', title: '离线缓存', onActivate: () => leave(onOpenDownload)),
      TvSettingEntry(id: 'setting-pip', title: '应用内小窗', onActivate: () => leave(onEnterInAppPip)),
      TvSettingEntry(
          id: 'setting-system-pip',
          title: '系统画中画',
          hint: systemPipSupported ? '' : '此设备不支持',
          isEnabled: () => systemPipSupported,
          onActivate: () => leave(onEnterSystemPip)),
    ]),
    if (moreSlots.isNotEmpty)
      TvSettingGroup('扩展工具', [
        for (final slot in moreSlots)
          TvSettingEntry(
            id: 'slot-${slot.uniqueKey}',
            title: slot.label.isNotEmpty ? slot.label : slot.id,
            onActivate: () => leave(() => runKernelSlotActions(context, slot)),
          ),
      ]),
  ]);
}
