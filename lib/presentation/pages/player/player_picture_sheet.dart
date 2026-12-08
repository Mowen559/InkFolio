import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/player/image_enhancement_service.dart';
import '../../../core/player/player_picture_config_service.dart';
import 'player_enhancement_section.dart';
import '../../../core/device/device_profile.dart';
import 'player_tv_picture_settings.dart';

/// 播放器画面均衡调节面板（亮度 / 对比度 / 饱和度 / 色调 / 伽马）
class PlayerPictureSheet extends StatefulWidget {
  final dynamic player;
  final ValueChanged<String>? onStatusToast;

  const PlayerPictureSheet({
    super.key,
    this.player,
    this.onStatusToast,
  });

  static Future<void> show(
    BuildContext context, {
    bool Function()? canApply,
    dynamic player,
    ValueChanged<String>? onStatusToast,
  }) {
    if (DeviceProfile.isTv(context)) return showTvPictureSettings(context, player, onStatusToast, canApply: canApply);
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => PlayerPictureSheet(player: player, onStatusToast: onStatusToast),
    );
  }

  @override
  State<PlayerPictureSheet> createState() => _PlayerPictureSheetState();
}

class _PlayerPictureSheetState extends State<PlayerPictureSheet> {
  PictureEqConfig _config = const PictureEqConfig();
  ImageEnhancementConfig _imageConfig = ImageEnhancementService.notifier.value;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final results = await Future.wait([
      PlayerPictureConfigService.loadConfig(),
      ImageEnhancementService.loadConfig(),
    ]);
    if (!mounted) return;
    setState(() {
      _config = results[0] as PictureEqConfig;
      _imageConfig = results[1] as ImageEnhancementConfig;
      _loading = false;
    });
  }

  void _updateConfig(PictureEqConfig next, {bool persist = false}) {
    setState(() => _config = next);
    unawaited(PlayerPictureConfigService.applyToPlayer(widget.player, next));
    if (persist) {
      unawaited(PlayerPictureConfigService.saveConfig(next));
    }
  }

  void _updateImageConfig(ImageEnhancementConfig next) {
    setState(() => _imageConfig = next);
    unawaited(ImageEnhancementService.saveConfig(next));
  }

  Future<void> _reset() async {
    final def = await PlayerPictureConfigService.resetConfig();
    final imgDef = await ImageEnhancementService.resetConfig();
    unawaited(PlayerPictureConfigService.applyToPlayer(widget.player, def));
    if (mounted) {
      setState(() {
        _config = def;
        _imageConfig = imgDef;
      });
      widget.onStatusToast?.call('已恢复默认画面均衡与画质增强参数');
    }
  }

  Widget _buildSlider({
    required String label,
    required int value,
    required ValueChanged<int> onChanged,
    required ValueChanged<int> onChangeEnd,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        children: [
          Row(
            children: [
              Text(label, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
              const Spacer(),
              Text(
                value > 0 ? '+$value' : '$value',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ],
          ),
          Slider(
            value: value.toDouble(),
            min: -100,
            max: 100,
            divisions: 200,
            onChanged: (v) => onChanged(v.round()),
            onChangeEnd: (v) => onChangeEnd(v.round()),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text('画面均衡调节', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  ),
                  TextButton.icon(
                    onPressed: _reset,
                    icon: const Icon(Icons.restart_alt_rounded, size: 17),
                    label: const Text('恢复默认'),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const Divider(height: 12),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                )
              else ...[
                _buildSlider(
                  label: '亮度 (Brightness)',
                  value: _config.brightness,
                  onChanged: (v) => _updateConfig(_config.copyWith(brightness: v)),
                  onChangeEnd: (v) => _updateConfig(_config.copyWith(brightness: v), persist: true),
                ),
                _buildSlider(
                  label: '对比度 (Contrast)',
                  value: _config.contrast,
                  onChanged: (v) => _updateConfig(_config.copyWith(contrast: v)),
                  onChangeEnd: (v) => _updateConfig(_config.copyWith(contrast: v), persist: true),
                ),
                _buildSlider(
                  label: '饱和度 (Saturation)',
                  value: _config.saturation,
                  onChanged: (v) => _updateConfig(_config.copyWith(saturation: v)),
                  onChangeEnd: (v) => _updateConfig(_config.copyWith(saturation: v), persist: true),
                ),
                _buildSlider(
                  label: '色调 (Hue)',
                  value: _config.hue,
                  onChanged: (v) => _updateConfig(_config.copyWith(hue: v)),
                  onChangeEnd: (v) => _updateConfig(_config.copyWith(hue: v), persist: true),
                ),
                _buildSlider(
                  label: '伽马 (Gamma)',
                  value: _config.gamma,
                  onChanged: (v) => _updateConfig(_config.copyWith(gamma: v)),
                  onChangeEnd: (v) => _updateConfig(_config.copyWith(gamma: v), persist: true),
                ),
                PlayerEnhancementSection(
                  config: _config,
                  imageConfig: _imageConfig,
                  onChangedImmediate: (next) => _updateConfig(next),
                  onChangedPersisted: (next) => _updateConfig(next, persist: true),
                  onImageConfigChanged: _updateImageConfig,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
