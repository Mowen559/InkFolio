import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/player/audio_sound_effect_service.dart';
import '../../../core/player/models/audio_sound_effect_config.dart';
import '../tv_focusable_card.dart';

/// 移动端 / TV 端音频声音调节器面板（10 段均衡器 / 环境混响 / 音调 / 3D 环绕）
class AudioSoundEffectSheet extends StatelessWidget {
  const AudioSoundEffectSheet({super.key});

  static Future<void> show(BuildContext context) {
    final isTv = DeviceProfile.isTv(context);
    if (isTv) {
      return showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620, maxHeight: 580),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: const AudioSoundEffectSheet(),
            ),
          ),
        ),
      );
    }

    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620, maxHeight: 640),
          child: const AudioSoundEffectSheet(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);
    final service = AudioSoundEffectService.instance;

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final cfg = service.config;
        return Focus(
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent &&
                (event.logicalKey == LogicalKeyboardKey.escape ||
                    event.logicalKey == LogicalKeyboardKey.goBack)) {
              Navigator.of(context).pop();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Container(
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: isTv
                  ? BorderRadius.circular(24)
                  : const BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 14, 14, 10),
                    child: Row(
                      children: [
                        Icon(Icons.equalizer_rounded, color: theme.colorScheme.primary, size: 20),
                        const SizedBox(width: 8),
                        const Text(
                          '声音调节器',
                          style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
                        ),
                        const Spacer(),
                        TextButton.icon(
                          onPressed: service.resetAll,
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: const Text('全部重置', style: TextStyle(fontSize: 12.5)),
                        ),
                        TvFocusable(
                          borderRadius: BorderRadius.circular(16),
                          scaleMultiplier: 1.08,
                          onTap: () => Navigator.of(context).pop(),
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.close_rounded, size: 20),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(18, 14, 18, 22),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildSectionHeader(
                            context,
                            title: '均衡器',
                            actionLabel: '重置',
                            onAction: service.resetEq,
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: kMusicEqPresets.map((preset) {
                              final selected = cfg.activePresetId == preset.id;
                              return TvFocusable(
                                key: Key('eq_preset_${preset.id}'),
                                borderRadius: BorderRadius.circular(10),
                                scaleMultiplier: 1.04,
                                onTap: () => service.applyPreset(preset.id),
                                builder: (_, focused) => Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? theme.colorScheme.primary
                                        : (focused
                                            ? theme.colorScheme.primary.withAlpha(32)
                                            : theme.colorScheme.surfaceContainerHighest.withAlpha(130)),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    preset.name,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                                      color: selected
                                          ? theme.colorScheme.onPrimary
                                          : theme.colorScheme.onSurface,
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 12),
                          GridView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: kMusicEqLabels.length,
                            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              mainAxisSpacing: 4,
                              crossAxisSpacing: 12,
                              childAspectRatio: 4.5,
                            ),
                            itemBuilder: (_, index) {
                              final gain = cfg.eqBands[index];
                              return Row(
                                children: [
                                  SizedBox(
                                    width: 28,
                                    child: Text(
                                      kMusicEqLabels[index],
                                      style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                                    ),
                                  ),
                                  Expanded(
                                    child: SliderTheme(
                                      data: SliderTheme.of(context).copyWith(
                                        trackHeight: 2.5,
                                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                                        overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                                      ),
                                      child: Slider(
                                        min: kMusicEqMinDb,
                                        max: kMusicEqMaxDb,
                                        divisions: 48,
                                        value: gain.clamp(kMusicEqMinDb, kMusicEqMaxDb),
                                        onChanged: (v) => service.setEqBand(index, v),
                                      ),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 34,
                                    child: Text(
                                      '${gain >= 0 ? '+' : ''}${gain.toStringAsFixed(0)}dB',
                                      textAlign: TextAlign.right,
                                      style: TextStyle(fontSize: 11, color: theme.hintColor),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 14),
                          _buildSectionHeader(
                            context,
                            title: '环境混响音效',
                            actionLabel: cfg.reverbId != null ? '关闭' : null,
                            onAction: cfg.reverbId != null ? () => service.toggleReverb(cfg.reverbId!) : null,
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: kMusicReverbPresets.map((preset) {
                              final selected = cfg.reverbId == preset.id;
                              return TvFocusable(
                                key: Key('reverb_preset_${preset.id}'),
                                borderRadius: BorderRadius.circular(10),
                                scaleMultiplier: 1.04,
                                onTap: () => service.toggleReverb(preset.id),
                                builder: (_, focused) => Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? theme.colorScheme.primary
                                        : (focused
                                            ? theme.colorScheme.primary.withAlpha(32)
                                            : theme.colorScheme.surfaceContainerHighest.withAlpha(130)),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    preset.name,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                                      color: selected
                                          ? theme.colorScheme.onPrimary
                                          : theme.colorScheme.onSurface,
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 14),
                          _buildSectionHeader(
                            context,
                            title: '音调升降 (${cfg.pitchRate.toStringAsFixed(2)}x)',
                            actionLabel: '重置',
                            onAction: service.resetPitch,
                          ),
                          Slider(
                            min: kMusicPitchMin,
                            max: kMusicPitchMax,
                            divisions: 100,
                            value: cfg.pitchRate.clamp(kMusicPitchMin, kMusicPitchMax),
                            onChanged: service.setPitchRate,
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              const Text(
                                '3D 立体环绕（建议耳机）',
                                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                              ),
                              const Spacer(),
                              Switch(
                                value: cfg.pannerEnabled,
                                onChanged: service.setPannerEnabled,
                              ),
                            ],
                          ),
                          if (cfg.pannerEnabled)
                            Row(
                              children: [
                                Text('声场宽度', style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
                                Expanded(
                                  child: Slider(
                                    min: 1,
                                    max: 30,
                                    divisions: 29,
                                    value: cfg.pannerRadius.toDouble(),
                                    onChanged: (v) => service.setPannerRadius(v.round()),
                                  ),
                                ),
                                Text('${cfg.pannerRadius}', style: TextStyle(fontSize: 12, color: theme.hintColor)),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSectionHeader(
    BuildContext context, {
    required String title,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return Row(
      children: [
        Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        const Spacer(),
        if (actionLabel != null && onAction != null)
          InkWell(
            onTap: onAction,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: Text(
                actionLabel,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
