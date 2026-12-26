import 'package:flutter/material.dart';
import '../../../core/player/external_media_config.dart';

/// Collapsible advanced settings for overriding default tracking thresholds & proxy URLs.
class ExternalMediaAdvancedSection extends StatelessWidget {
  final TextEditingController tmdbUrlCtrl;
  final TextEditingController traktUrlCtrl;
  final TextEditingController theIntroDbUrlCtrl;
  final TextEditingController introDbAppUrlCtrl;
  final int watchedPercent;
  final int minDurationSeconds;
  final int countdownSeconds;
  final ValueChanged<int> onWatchedPercentChanged;
  final ValueChanged<int> onMinDurationChanged;
  final ValueChanged<int> onCountdownChanged;
  final VoidCallback onResetDefaults;

  const ExternalMediaAdvancedSection({
    super.key,
    required this.tmdbUrlCtrl,
    required this.traktUrlCtrl,
    required this.theIntroDbUrlCtrl,
    required this.introDbAppUrlCtrl,
    required this.watchedPercent,
    required this.minDurationSeconds,
    required this.countdownSeconds,
    required this.onWatchedPercentChanged,
    required this.onMinDurationChanged,
    required this.onCountdownChanged,
    required this.onResetDefaults,
  });

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('高级规则与反代地址', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
      subtitle: const Text('统一归属 toolkit-series-tracker 与 TMDB 刮削底座配置', style: TextStyle(fontSize: 11.5)),
      childrenPadding: const EdgeInsets.only(bottom: 8),
      children: [
        _buildUrlField(tmdbUrlCtrl, 'TMDB API 地址', ExternalMediaIntegrationConfig.defaultTmdbApiBaseUrl),
        const SizedBox(height: 8),
        _buildUrlField(traktUrlCtrl, 'Trakt API 地址', ExternalMediaIntegrationConfig.defaultTraktApiBaseUrl),
        const SizedBox(height: 8),
        _buildUrlField(theIntroDbUrlCtrl, 'TheIntroDB 地址', ExternalMediaIntegrationConfig.defaultTheIntroDbBaseUrl),
        const SizedBox(height: 8),
        _buildUrlField(introDbAppUrlCtrl, 'IntroDB.app 地址', ExternalMediaIntegrationConfig.defaultIntroDbAppBaseUrl),
        const SizedBox(height: 10),
        _buildSliderRow(
          label: '自动已看阈值',
          valueText: '$watchedPercent%',
          value: watchedPercent.toDouble(),
          min: 50,
          max: 98,
          divisions: 48,
          onChanged: (v) => onWatchedPercentChanged(v.round()),
        ),
        _buildSliderRow(
          label: '有效最小时长',
          valueText: '${minDurationSeconds}s',
          value: minDurationSeconds.toDouble(),
          min: 10,
          max: 600,
          divisions: 59,
          onChanged: (v) => onMinDurationChanged(v.round()),
        ),
        _buildSliderRow(
          label: '跳过倒计时',
          valueText: countdownSeconds == 0 ? '立即' : '${countdownSeconds}s',
          value: countdownSeconds.toDouble(),
          min: 0,
          max: 15,
          divisions: 15,
          onChanged: (v) => onCountdownChanged(v.round()),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '安全限制：远程反代必须使用 https://（仅 localhost / 127.0.0.1 / ::1 允许明文 http://）',
            style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor),
          ),
        ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: onResetDefaults,
            icon: const Icon(Icons.restore, size: 16),
            label: const Text('恢复默认参数'),
          ),
        ),
      ],
    );
  }

  Widget _buildUrlField(TextEditingController ctrl, String label, String hint) {
    return TextField(
      controller: ctrl,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
    );
  }

  Widget _buildSliderRow({
    required String label,
    required String valueText,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
  }) {
    return Row(
      children: [
        SizedBox(width: 86, child: Text(label, style: const TextStyle(fontSize: 12))),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(
            valueText,
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}
