import 'package:flutter/material.dart';
import '../../../core/audio/audio_service.dart';
import '../tv_focusable_card.dart';

/// 枕音「听书/评书/播客」专属快捷状态胶囊条与跳过/文稿弹窗 (AudiobookQuickActionBar)
class AudiobookQuickActionBar extends StatelessWidget {
  final AudioService audio;

  const AudiobookQuickActionBar({super.key, required this.audio});

  static String modeBadgeLabel(AudioMode mode) => switch (mode) {
        AudioMode.pingshu => '评书',
        AudioMode.podcast => '播客',
        AudioMode.radio => '电台',
        _ => '听书',
      };

  static Future<void> showSkipConfigDialog(BuildContext context, AudioService audio) {
    var intro = audio.activeSkipIntroSec;
    var outro = audio.activeSkipOutroSec;
    const presets = [0, 5, 10, 15, 20, 30];

    return showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('片头/片尾自动跳过（按本书独立记忆）'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('跳过片头：$intro 秒', style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: presets
                    .map((s) => ChoiceChip(
                          label: Text(s == 0 ? '不跳过' : '${s}s'),
                          selected: intro == s,
                          onSelected: (_) => setLocal(() => intro = s),
                        ))
                    .toList(),
              ),
              const SizedBox(height: 14),
              Text('跳过片尾：$outro 秒', style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: presets
                    .map((s) => ChoiceChip(
                          label: Text(s == 0 ? '不跳过' : '${s}s'),
                          selected: outro == s,
                          onSelected: (_) => setLocal(() => outro = s),
                        ))
                    .toList(),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                audio.updateCurrentBookPrefs(skipIntroSec: intro, skipOutroSec: outro);
                Navigator.pop(ctx);
              },
              child: const Text('保存生效'),
            ),
          ],
        ),
      ),
    );
  }

  static Future<void> showTranscriptInputDialog(BuildContext context, AudioService audio) {
    final ctrl = TextEditingController();
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('听书同步原文文稿'),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: ctrl,
            maxLines: 8,
            decoration: const InputDecoration(
              hintText: '粘贴本集对应小说正文，将按音频总时长与段落字数比例生成随听时间轴...',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              final text = ctrl.text.trim();
              if (text.isNotEmpty) audio.applySyncTranscriptText(text);
              Navigator.pop(ctx);
            },
            child: const Text('生成随听文稿'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final intro = audio.activeSkipIntroSec;
    final outro = audio.activeSkipOutroSec;
    final skipLabel = (intro > 0 || outro > 0) ? '跳过 ${intro}s/${outro}s' : '片头/尾';

    return Padding(
      key: const Key('audiobook_quick_action_bar'),
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 6,
        runSpacing: 6,
        children: [
          _pill(
            theme: theme,
            label: modeBadgeLabel(audio.currentAudioMode),
            highlighted: true,
          ),
          _pill(
            key: const Key('audiobook_rate_pill'),
            theme: theme,
            icon: Icons.speed_rounded,
            label: '${audio.playbackRate.toStringAsFixed(2)}x 记忆',
            highlighted: (audio.playbackRate - 1.0).abs() >= 0.01,
            onTap: () {
              const rates = [1.0, 1.25, 1.5, 1.75, 2.0, 2.5];
              final cur = rates.indexWhere((r) => (r - audio.playbackRate).abs() < 0.05);
              final next = rates[(cur + 1) % rates.length];
              audio.setPlaybackRate(next);
            },
          ),
          _pill(
            key: const Key('audiobook_skip_pill'),
            theme: theme,
            icon: Icons.fast_forward_rounded,
            label: skipLabel,
            highlighted: intro > 0 || outro > 0,
            onTap: () => showSkipConfigDialog(context, audio),
          ),
          _pill(
            key: const Key('audiobook_transcript_pill'),
            theme: theme,
            icon: Icons.menu_book_rounded,
            label: '文稿同步',
            onTap: () => showTranscriptInputDialog(context, audio),
          ),
        ],
      ),
    );
  }

  Widget _pill({
    Key? key,
    required ThemeData theme,
    IconData? icon,
    required String label,
    bool highlighted = false,
    VoidCallback? onTap,
  }) {
    final child = Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: highlighted ? theme.colorScheme.primary.withAlpha(26) : theme.colorScheme.surfaceContainerHighest.withAlpha(110),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: highlighted ? theme.colorScheme.primary.withAlpha(90) : theme.dividerColor.withAlpha(60),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: highlighted ? theme.colorScheme.primary : theme.hintColor),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: highlighted ? FontWeight.w600 : FontWeight.w500,
              color: highlighted ? theme.colorScheme.primary : theme.colorScheme.onSurface,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return SizedBox(key: key, child: child);
    return TvFocusable(key: key, borderRadius: BorderRadius.circular(14), scaleMultiplier: 1.06, onTap: onTap, child: child);
  }
}

/// 广播电台 Live 直播流指示条（隐藏误导进度条，显示 LIVE 与重连）
class RadioLiveIndicatorBar extends StatelessWidget {
  final AudioService audio;

  const RadioLiveIndicatorBar({super.key, required this.audio});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final track = audio.currentTrack;
    final epg = audio.currentLyricLine.isNotEmpty ? audio.currentLyricLine : (track?.artist ?? '广播直播');
    return Container(
      key: const Key('radio_live_indicator_bar'),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer.withAlpha(70),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.colorScheme.error.withAlpha(80)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: theme.colorScheme.error, borderRadius: BorderRadius.circular(8)),
            child: const Text('LIVE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              epg,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
          if (track != null)
            TextButton.icon(
              onPressed: () => audio.playTrack(track),
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('重连', style: TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }
}
