import 'package:flutter/material.dart';
import '../../../core/player/sleep_timer_service.dart';
import '../../pages/player/tv_settings_models.dart';

Future<void> showTvSleepSettings(BuildContext context, ValueChanged<String>? onStatus) {
  final sleep = SleepTimerService.instance;
  var minutes = sleep.remainingMinutes > 0 ? sleep.remainingMinutes.clamp(1,240) : 30;
  return showTvSettings(context, title:'定时关闭', groups:[TvSettingGroup('定时',[
    for (final duration in [15,30,45,60,90,120]) TvSettingEntry(id:'sleep-$duration',title:'$duration 分钟后暂停',
      isSelected:()=>sleep.isActive && !sleep.stopAfterCurrent && sleep.remainingMinutes==duration,
      onActivate:(){sleep.startTimer(duration);onStatus?.call('将在 $duration 分钟后暂停');}),
    TvSettingEntry(id:'sleep-custom',title:'自定义时长',value:()=>'$minutes 分钟',hint:'左右调节，每次 5 分钟；确认开始计时',
      onStep:(step){minutes=(minutes+step*5).clamp(1,240);},onActivate:(){sleep.startTimer(minutes);onStatus?.call('定时已开启');}),
    TvSettingEntry(id:'sleep-add',title:'延长 10 分钟',onActivate:()=>sleep.addMinutes(10)),
    TvSettingEntry(id:'sleep-after-current',title:'播完当前内容后暂停',isSelected:()=>sleep.stopAfterCurrent,
      onActivate:()=>sleep.setStopAfterCurrent(!sleep.stopAfterCurrent)),
    TvSettingEntry(id:'sleep-cancel',title:'关闭定时',value:()=>sleep.isActive?sleep.formattedRemaining:'未开启',
      onActivate:(){sleep.cancel();onStatus?.call('定时已关闭');}),
  ])]);
}
