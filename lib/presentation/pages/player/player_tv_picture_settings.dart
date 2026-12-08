import 'package:flutter/material.dart';
import '../../../core/player/image_enhancement_service.dart';
import '../../../core/player/player_picture_config_service.dart';
import 'player_tv_settings.dart';
import 'tv_settings_models.dart';

Future<void> showTvPictureSettings(BuildContext context, dynamic player, ValueChanged<String>? onStatus, {bool Function()? canApply}) async {
  var config = await PlayerPictureConfigService.loadConfig();
  var image = await ImageEnhancementService.loadConfig();
  if (!context.mounted || canApply?.call() == false) return;
  Future<void> apply(PictureEqConfig next) async {
    await PlayerPictureConfigService.applyToPlayer(player, next);
    await PlayerPictureConfigService.saveConfig(next); config = next;
  }
  TvSettingEntry numeric(String id, String title, int Function() value, PictureEqConfig Function(int) update) =>
    TvSettingEntry(id: id, title: title, value: () => value().toString(), hint: '左右调节，每次 5',
      onStep: (step) => apply(update((value() + step*5).clamp(-100,100))));
  await showTvSettings(context, title: '画面均衡与增强', canApply: canApply, groups: [
    TvSettingGroup('画面均衡', [
      numeric('picture-brightness','亮度',() => config.brightness,(v) => config.copyWith(brightness:v)),
      numeric('picture-contrast','对比度',() => config.contrast,(v) => config.copyWith(contrast:v)),
      numeric('picture-saturation','饱和度',() => config.saturation,(v) => config.copyWith(saturation:v)),
      numeric('picture-hue','色调',() => config.hue,(v) => config.copyWith(hue:v)),
      numeric('picture-gamma','伽马',() => config.gamma,(v) => config.copyWith(gamma:v)),
      TvSettingEntry(id:'picture-reset',title:'恢复默认画面参数',onActivate:() async {
        await apply(const PictureEqConfig()); image = await ImageEnhancementService.resetConfig(); onStatus?.call('已恢复默认画面参数');
      }),
    ]),
    TvSettingGroup('画质增强', [
      TvSettingEntry(id:'picture-super-res',title:'超分与去模糊',value:()=>config.superResMode,
        onActivate:()=>showTvChoices<String>(context,canApply:canApply,title:'超分与去模糊',current:()=>config.superResMode,
          options:[('关闭','off'),('动漫修复','anime_restore'),('去模糊','anime_deblur'),('超分辨率','fsrcnnx')],
          onSelect:(mode)=>apply(config.copyWith(superResMode:mode)))),
      TvSettingEntry(id:'picture-cas',title:'自适应锐化',value:()=>'${config.casIntensity}%',hint:'左右调节，每次 5%',
        onStep:(step)=>apply(config.copyWith(casIntensity:(config.casIntensity + step*5).clamp(0,100)))),
      TvSettingEntry(id:'picture-deband',title:'去色带抗块状伪影',value:()=>config.deband?'开启':'关闭',
        onActivate:()=>apply(config.copyWith(deband:!config.deband))),
      TvSettingEntry(id:'picture-image',title:'海报与封面清晰度修复',value:()=>image.enabled?'开启':'关闭',
        onActivate:() async { final next=image.copyWith(enabled:!image.enabled); await ImageEnhancementService.saveConfig(next); image=next; }),
    ]),
  ]);
}
