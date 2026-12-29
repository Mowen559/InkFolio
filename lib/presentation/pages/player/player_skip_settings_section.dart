import 'package:flutter/material.dart';
import '../../../core/player/player_skip_intro_outro.dart';
import 'external_media_integration_sheet.dart';

String _formatSkipSecs(int totalSeconds) {
  final clamped = totalSeconds < 0 ? 0 : totalSeconds;
  final m = (clamped ~/ 60).toString().padLeft(2, '0');
  final s = (clamped % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

/// 底部进度条上方的片头/片尾快捷记忆胶囊条
class PlayerSkipQuickBar extends StatelessWidget {
  final Duration position;
  final Duration duration;
  final SeriesSkipRule? rule;
  final bool hasNextEpisode;
  final VoidCallback onMarkIntroNow;
  final VoidCallback onSkipOutroAndRemember;

  const PlayerSkipQuickBar({
    super.key,
    required this.position,
    required this.duration,
    required this.rule,
    required this.hasNextEpisode,
    required this.onMarkIntroNow,
    required this.onSkipOutroAndRemember,
  });

  @override
  Widget build(BuildContext context) {
    final showIntro = PlayerSkipEpisodeController.shouldShowQuickIntroPill(position, duration);
    final showOutro = PlayerSkipEpisodeController.shouldShowQuickOutroPill(position, duration, rule: rule);
    if (!showIntro && !showOutro) return const SizedBox.shrink();

    final remaining = (duration - position).inSeconds.clamp(0, duration.inSeconds);
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          if (showIntro)
            _buildPill(
              icon: Icons.fast_forward_rounded,
              color: rule?.hasIntro == true ? Colors.amberAccent : Colors.lightBlueAccent,
              label: rule?.hasIntro == true
                  ? '更新片头 (${_formatSkipSecs(position.inSeconds)})'
                  : '记为片头 (${_formatSkipSecs(position.inSeconds)})',
              onTap: onMarkIntroNow,
            )
          else
            const SizedBox.shrink(),
          if (showOutro)
            _buildPill(
              icon: Icons.skip_next_rounded,
              color: Colors.cyanAccent,
              label: hasNextEpisode
                  ? '跳过片尾并记忆 (剩 ${_formatSkipSecs(remaining)})'
                  : '记为片尾 (剩 ${_formatSkipSecs(remaining)})',
              onTap: onSkipOutroAndRemember,
            ),
        ],
      ),
    );
  }

  Widget _buildPill({
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.black.withOpacity(0.68),
      shape: StadiumBorder(side: BorderSide(color: color.withOpacity(0.55), width: 1)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 进度条上的片头/片尾打点可视化细竖线
class PlayerSkipProgressMarkers extends StatelessWidget {
  final Duration duration;
  final SeriesSkipRule? rule;

  const PlayerSkipProgressMarkers({
    super.key,
    required this.duration,
    required this.rule,
  });

  @override
  Widget build(BuildContext context) {
    final total = duration.inSeconds;
    final r = rule;
    if (total <= 0 || r == null || !r.hasAnyRule) return const SizedBox.shrink();

    return Positioned.fill(
      child: IgnorePointer(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: LayoutBuilder(
            builder: (_, constraints) {
              final width = constraints.maxWidth;
              if (width <= 0) return const SizedBox.shrink();
              final introFrac = r.hasIntro ? (r.introSeconds! / total).clamp(0.0, 0.95) : null;
              final outroFrac = r.hasOutro ? ((total - r.outroSeconds!) / total).clamp(0.05, 1.0) : null;
              return Stack(
                alignment: Alignment.center,
                children: [
                  if (introFrac != null)
                    Positioned(
                      left: (introFrac * width - 1.5).clamp(0.0, width - 3.0),
                      child: Container(
                        width: 3,
                        height: 10,
                        decoration: BoxDecoration(
                          color: Colors.amberAccent,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  if (outroFrac != null)
                    Positioned(
                      left: (outroFrac * width - 1.5).clamp(0.0, width - 3.0),
                      child: Container(
                        width: 3,
                        height: 10,
                        decoration: BoxDecoration(
                          color: Colors.cyanAccent,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 顶栏「更多设置」面板内的片头片尾记忆调节区块
class PlayerSkipSettingsSection extends StatefulWidget {
  final String seriesName;
  final SeriesSkipRule? initialRule;
  final Duration currentPosition;
  final Duration totalDuration;
  final ValueChanged<SeriesSkipRule?> onRuleChanged;

  const PlayerSkipSettingsSection({
    super.key,
    required this.seriesName,
    required this.initialRule,
    required this.currentPosition,
    required this.totalDuration,
    required this.onRuleChanged,
  });

  @override
  State<PlayerSkipSettingsSection> createState() => _PlayerSkipSettingsSectionState();
}

class _PlayerSkipSettingsSectionState extends State<PlayerSkipSettingsSection> {
  late int _introSecs;
  late int _outroSecs;
  late bool _autoSkip;

  @override
  void initState() {
    super.initState();
    _introSecs = widget.initialRule?.introSeconds ?? 0;
    _outroSecs = widget.initialRule?.outroSeconds ?? 0;
    _autoSkip = widget.initialRule?.autoSkipIntro ?? true;
  }

  void _emitUpdate() {
    if (_introSecs <= 0 && _outroSecs <= 0) {
      widget.onRuleChanged(null);
      return;
    }
    final next = SeriesSkipRule(
      seriesKey: widget.initialRule?.seriesKey ?? '',
      seriesName: widget.seriesName,
      introSeconds: _introSecs > 0 ? _introSecs : null,
      outroSeconds: _outroSecs > 0 ? _outroSecs : null,
      autoSkipIntro: _autoSkip,
      autoSkipOutro: _autoSkip,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    widget.onRuleChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final curPosSecs = widget.currentPosition.inSeconds;
    final remSecs = (widget.totalDuration - widget.currentPosition).inSeconds.clamp(0, 3600);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.fast_forward_rounded, size: 18),
            const SizedBox(width: 6),
            const Text('片头片尾记忆', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const Spacer(),
            if (_introSecs > 0 && _outroSecs > 0)
              TextButton(
                key: const ValueKey('skip-clear-all'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: () {
                  setState(() {
                    _introSecs = 0;
                    _outroSecs = 0;
                  });
                  _emitUpdate();
                },
                child: const Text('清除全部', style: TextStyle(fontSize: 12)),
              ),
            Switch(
              value: _autoSkip,
              onChanged: (val) {
                setState(() => _autoSkip = val);
                if (_introSecs > 0 || _outroSecs > 0) _emitUpdate();
              },
            ),
          ],
        ),
        _buildAdjustRow(
          theme: theme,
          label: '跳过片头',
          valueText: _introSecs > 0 ? _formatSkipSecs(_introSecs) : '未设置',
          onMinus: _introSecs > 0
              ? () {
                  setState(() => _introSecs = (_introSecs - 5).clamp(0, 600));
                  _emitUpdate();
                }
              : null,
          onPlus: () {
            setState(() => _introSecs = (_introSecs + 5).clamp(0, 600));
            _emitUpdate();
          },
          quickLabel: '设为当前 (${_formatSkipSecs(curPosSecs)})',
          onQuick: curPosSecs > 0
              ? () {
                  setState(() {
                    _introSecs = curPosSecs.clamp(1, 600);
                    _autoSkip = true;
                  });
                  _emitUpdate();
                }
              : null,
          clearKey: const ValueKey('skip-clear-intro'),
          clearLabel: '清除片头',
          onClear: _introSecs > 0
              ? () {
                  setState(() => _introSecs = 0);
                  _emitUpdate();
                }
              : null,
        ),
        const SizedBox(height: 6),
        _buildAdjustRow(
          theme: theme,
          label: '跳过片尾',
          valueText: _outroSecs > 0 ? '剩 ${_formatSkipSecs(_outroSecs)}' : '未设置',
          onMinus: _outroSecs > 0
              ? () {
                  setState(() => _outroSecs = (_outroSecs - 5).clamp(0, 600));
                  _emitUpdate();
                }
              : null,
          onPlus: () {
            setState(() => _outroSecs = (_outroSecs + 5).clamp(0, 600));
            _emitUpdate();
          },
          quickLabel: '设为剩余 (${_formatSkipSecs(remSecs)})',
          onQuick: widget.totalDuration.inSeconds > 15 && remSecs >= 3 && remSecs <= 600
              ? () {
                  setState(() {
                    _outroSecs = remSecs;
                    _autoSkip = true;
                  });
                  _emitUpdate();
                }
              : null,
          clearKey: const ValueKey('skip-clear-outro'),
          clearLabel: '清除片尾',
          onClear: _outroSecs > 0
              ? () {
                  setState(() => _outroSecs = 0);
                  _emitUpdate();
                }
              : null,
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: Text(
                '按剧集《${widget.seriesName}》自动记忆，后续分集连播与换源均自动生效',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: theme.hintColor),
              ),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
              onPressed: () => ExternalMediaIntegrationSheet.show(context),
              icon: const Icon(Icons.cloud_sync_outlined, size: 14),
              label: const Text('TMDB / Trakt', style: TextStyle(fontSize: 11)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildAdjustRow({
    required ThemeData theme,
    required String label,
    required String valueText,
    required VoidCallback? onMinus,
    required VoidCallback onPlus,
    required String quickLabel,
    required VoidCallback? onQuick,
    Key? clearKey,
    String? clearLabel,
    VoidCallback? onClear,
  }) {
    final row = Row(
      children: [
        SizedBox(width: 58, child: Text(label, style: const TextStyle(fontSize: 12.5))),
        SizedBox(
          width: 66,
          child: Text(
            valueText,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: theme.colorScheme.primary),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.remove_circle_outline, size: 19),
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          onPressed: onMinus,
        ),
        IconButton(
          icon: const Icon(Icons.add_circle_outline, size: 19),
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          onPressed: onPlus,
        ),
        const SizedBox(width: 4),
        Expanded(
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              textStyle: const TextStyle(fontSize: 11.5),
            ),
            onPressed: onQuick,
            child: Text(quickLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
      ],
    );
    if (onClear == null || clearLabel == null) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        row,
        TextButton(
          key: clearKey,
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            minimumSize: Size.zero,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            foregroundColor: theme.colorScheme.error,
          ),
          onPressed: onClear,
          child: Text(clearLabel, style: const TextStyle(fontSize: 11.5)),
        ),
      ],
    );
  }
}
