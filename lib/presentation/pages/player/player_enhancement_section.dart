import 'package:flutter/material.dart';
import '../../../core/player/image_enhancement_service.dart';
import '../../../core/player/player_picture_config_service.dart';

/// 播放器画面面板：超分、去模糊、CAS 锐化与海报修复调控区（兼顾手机与遥控器操作）
class PlayerEnhancementSection extends StatelessWidget {
  final PictureEqConfig config;
  final ImageEnhancementConfig imageConfig;
  final ValueChanged<PictureEqConfig> onChangedImmediate;
  final ValueChanged<PictureEqConfig> onChangedPersisted;
  final ValueChanged<ImageEnhancementConfig> onImageConfigChanged;

  const PlayerEnhancementSection({
    super.key,
    required this.config,
    required this.imageConfig,
    required this.onChangedImmediate,
    required this.onChangedPersisted,
    required this.onImageConfigChanged,
  });

  static const List<({String mode, String label})> _modes = [
    (mode: 'off', label: '关闭'),
    (mode: 'anime_restore', label: '动漫超分'),
    (mode: 'anime_deblur', label: '去模糊超分'),
    (mode: 'fsrcnnx', label: '实景超分'),
  ];

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 20),
        const Text(
          '超分与模糊修复',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          '手机或老旧电视建议优先使用轻度 CAS 锐化或去模糊超分',
          style: TextStyle(fontSize: 11.5, color: Theme.of(context).hintColor),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _modes.map((m) {
            final selected = config.superResMode == m.mode;
            return ChoiceChip(
              label: Text(m.label),
              selected: selected,
              onSelected: (_) => onChangedPersisted(config.copyWith(superResMode: m.mode)),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            const Text('自适应锐化 (CAS)', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
            const Spacer(),
            Text(
              '${config.casIntensity}%',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: primary),
            ),
          ],
        ),
        Slider(
          value: config.casIntensity.toDouble(),
          min: 0,
          max: 100,
          divisions: 20,
          onChanged: (v) => onChangedImmediate(config.copyWith(casIntensity: v.round())),
          onChangeEnd: (v) => onChangedPersisted(config.copyWith(casIntensity: v.round())),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('去色带抗块状伪影 (Deband)', style: TextStyle(fontSize: 13.5)),
          value: config.deband,
          onChanged: (v) => onChangedPersisted(config.copyWith(deband: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('海报与封面清晰度修复', style: TextStyle(fontSize: 13.5)),
          subtitle: const Text('开启高精度缩放与局部锐化，老旧设备可按需关闭', style: TextStyle(fontSize: 11.5)),
          value: imageConfig.enabled,
          onChanged: (v) => onImageConfigChanged(imageConfig.copyWith(enabled: v)),
        ),
      ],
    );
  }
}
