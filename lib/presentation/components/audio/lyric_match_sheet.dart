import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/player/audio_service.dart';
import '../../../core/player/lyrics/lyric_match_engine.dart';
import '../../../core/player/lyrics/lyric_matcher_cleaner.dart';
import '../../../core/player/lyrics/lyric_matcher_models.dart';
import '../tv_focusable_card.dart';

/// 音频大舞台歌词自动匹配、多源候选切换、时间偏移微调与本地 LRC 导入底板
class LyricMatchSheet {
  static Future<void> show(BuildContext context, AudioService audio) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _LyricMatchSheetBody(audio: audio),
    );
  }
}

class _LyricMatchSheetBody extends StatefulWidget {
  final AudioService audio;
  const _LyricMatchSheetBody({required this.audio});

  @override
  State<_LyricMatchSheetBody> createState() => _LyricMatchSheetBodyState();
}

class _LyricMatchSheetBodyState extends State<_LyricMatchSheetBody> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _artistCtrl;
  bool _searching = false;
  String? _statusText;
  List<LyricCandidate> _candidates = [];

  @override
  void initState() {
    super.initState();
    final track = widget.audio.currentTrack;
    final cleaned = LyricMatcherScorer.cleanTrackMetadata(track?.title ?? '', track?.artist ?? '');
    _titleCtrl = TextEditingController(text: cleaned.cleanTitle);
    _artistCtrl = TextEditingController(text: cleaned.cleanArtist == '未知歌手' ? '' : cleaned.cleanArtist);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _artistCtrl.dispose();
    super.dispose();
  }

  Future<void> _searchCandidates() async {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) return;
    setState(() {
      _searching = true;
      _statusText = null;
    });
    try {
      final durSec = widget.audio.duration.inSeconds > 0
          ? widget.audio.duration.inSeconds
          : widget.audio.currentTrack?.duration?.inSeconds;
      final results = await LyricMatchEngine.instance.searchCandidates(
        title: title,
        artist: _artistCtrl.text.trim(),
        durationSec: durSec,
      );
      if (!mounted) return;
      setState(() {
        _candidates = results;
        _searching = false;
        _statusText = results.isEmpty ? '五源暂未检索到匹配歌词，可调整歌名或导入本地 LRC' : null;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _searching = false;
          _statusText = '在线检索异常，可尝试导入本地 LRC 文件';
        });
      }
    }
  }

  Future<void> _autoRematch() async {
    final track = widget.audio.currentTrack;
    if (track == null) return;
    setState(() {
      _searching = true;
      _statusText = '正在五源并发自动识别...';
    });
    final durSec = widget.audio.duration.inSeconds > 0 ? widget.audio.duration.inSeconds : track.duration?.inSeconds;
    final outcome = await LyricMatchEngine.instance.autoMatch(
      title: _titleCtrl.text.trim().isNotEmpty ? _titleCtrl.text.trim() : track.title,
      artist: _artistCtrl.text.trim(),
      album: track.album,
      durationSec: durSec,
      mediaUrl: track.url,
      isAudiobook: false,
      bypassCache: true,
    );
    if (!mounted) return;
    setState(() {
      _searching = false;
      _candidates = outcome.candidates;
    });
    if (outcome.matched && outcome.lyric.isNotEmpty) {
      widget.audio.setLyric(outcome.lyric, sourceLabel: outcome.sourceLabel);
      Navigator.pop(context);
    } else {
      setState(() => _statusText = '五源暂未检索到可用歌词，可调整歌名或导入本地 LRC');
    }
  }

  Future<void> _applyCandidate(LyricCandidate candidate) async {
    final track = widget.audio.currentTrack;
    widget.audio.setLyric(candidate.lyric, sourceLabel: candidate.sourceLabel);
    if (track != null) {
      await LyricMatchEngine.instance.saveManualSelection(
        title: track.title,
        artist: track.artist,
        durationSec: widget.audio.duration.inSeconds > 0 ? widget.audio.duration.inSeconds : track.duration?.inSeconds,
        lyric: candidate.lyric,
        source: candidate.source,
        sourceLabel: candidate.sourceLabel,
      );
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _importLocalLrc() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['lrc', 'txt'],
    );
    final path = picked?.files.single.path;
    if (path == null || path.isEmpty || !mounted) return;
    final text = await LyricMatchEngine.readLrcFileWithEncodingFallback(path);
    if (!mounted) return;
    if (text != null && text.trim().isNotEmpty) {
      widget.audio.setLyric(text, sourceLabel: '本地导入歌词');
      Navigator.pop(context);
    } else {
      setState(() => _statusText = '未能读取所选本地歌词文件');
    }
  }

  String _formatSec(int? sec) {
    if (sec == null || sec <= 0) return '';
    return '${(sec ~/ 60).toString().padLeft(2, '0')}:${(sec % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);
    final audio = widget.audio;
    final maxH = (MediaQuery.sizeOf(context).height * 0.78).clamp(340.0, 640.0);
    final offsetSec = (audio.lyricOffsetMs / 1000.0).toStringAsFixed(1);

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
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxH),
          child: Container(
            decoration: BoxDecoration(
              color: theme.cardColor,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            ),
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
            child: SafeArea(
              top: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: Colors.grey.withOpacity(0.35),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      const Text('歌词匹配与时间微调', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      const Spacer(),
                      Text(
                        audio.currentTrack?.lyricSource ?? (audio.parsedLyrics.isNotEmpty ? '已加载歌词' : '未匹配歌词'),
                        style: TextStyle(fontSize: 11.5, color: theme.colorScheme.primary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Text('时间偏移', style: TextStyle(fontSize: 12.5)),
                      const SizedBox(width: 8),
                      _pillAction(
                        label: '-0.5s',
                        autoFocus: isTv,
                        theme: theme,
                        onTap: () => setState(() => audio.adjustLyricOffset(-500)),
                      ),
                      const SizedBox(width: 6),
                      _pillAction(
                        label: '${audio.lyricOffsetMs >= 0 ? '+' : ''}${offsetSec}s',
                        theme: theme,
                        isPrimary: true,
                        onTap: () => setState(() => audio.resetLyricOffset()),
                      ),
                      const SizedBox(width: 6),
                      _pillAction(
                        label: '+0.5s',
                        theme: theme,
                        onTap: () => setState(() => audio.adjustLyricOffset(500)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: _titleCtrl,
                          textInputAction: TextInputAction.search,
                          onSubmitted: (_) => _searchCandidates(),
                          decoration: InputDecoration(
                            hintText: '歌名',
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _artistCtrl,
                          textInputAction: TextInputAction.search,
                          onSubmitted: (_) => _searchCandidates(),
                          decoration: InputDecoration(
                            hintText: '歌手(可选)',
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      TvFocusable(
                        borderRadius: BorderRadius.circular(12),
                        scaleMultiplier: 1.05,
                        onTap: _searching ? null : _searchCandidates,
                        builder: (_, isFocused) => Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                          decoration: BoxDecoration(
                            color: _searching
                                ? theme.disabledColor
                                : (isFocused ? theme.colorScheme.primary : theme.colorScheme.primary.withAlpha(220)),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text('搜索', style: TextStyle(color: theme.colorScheme.onPrimary, fontWeight: FontWeight.w600)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      _pillAction(
                        label: '五源自动识别',
                        icon: Icons.auto_fix_high_rounded,
                        theme: theme,
                        onTap: _searching ? null : _autoRematch,
                      ),
                      _pillAction(
                        label: '导入本地 LRC',
                        icon: Icons.upload_file_rounded,
                        theme: theme,
                        onTap: _searching ? null : _importLocalLrc,
                      ),
                    ],
                  ),
                  if (_statusText != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(_statusText!, style: TextStyle(fontSize: 12, color: theme.hintColor)),
                    ),
                  Flexible(
                    child: _searching
                        ? const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
                        : _candidates.isEmpty
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(20),
                                  child: Text(
                                    '点击「搜索」对比网易云 / 酷狗 / 酷我 / QQ / LRCLIB 五源候选，或导入本地 LRC',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 12.5, color: theme.hintColor),
                                  ),
                                ),
                              )
                            : ListView.separated(
                                itemCount: _candidates.length,
                                separatorBuilder: (_, __) => const Divider(height: 1),
                                itemBuilder: (_, idx) {
                                  final c = _candidates[idx];
                                  final durText = _formatSec(c.durationSec);
                                  return TvFocusable(
                                    borderRadius: BorderRadius.circular(10),
                                    scaleMultiplier: 1.015,
                                    onTap: () => _applyCandidate(c),
                                    builder: (_, isFocused) => Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: isFocused ? theme.colorScheme.primaryContainer.withAlpha(120) : Colors.transparent,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
                                                Text(
                                                  '${c.artist}${durText.isNotEmpty ? ' · $durText' : ''} · ${c.sourceLabel}',
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(fontSize: 12, color: theme.hintColor),
                                                ),
                                              ],
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: theme.colorScheme.primary.withOpacity(0.12),
                                              borderRadius: BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              '${c.score}分',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.bold,
                                                color: theme.colorScheme.primary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _pillAction({
    required String label,
    required ThemeData theme,
    required VoidCallback? onTap,
    IconData? icon,
    bool autoFocus = false,
    bool isPrimary = false,
  }) {
    return TvFocusable(
      autoFocus: autoFocus,
      borderRadius: BorderRadius.circular(10),
      scaleMultiplier: 1.05,
      onTap: onTap,
      builder: (_, isFocused) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: isFocused
              ? theme.colorScheme.primary.withAlpha(38)
              : theme.colorScheme.surfaceContainerHighest.withAlpha(110),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isFocused ? theme.colorScheme.primary : theme.dividerColor.withAlpha(90),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 15, color: theme.colorScheme.primary),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isPrimary || isFocused ? FontWeight.bold : FontWeight.w500,
                color: isPrimary ? theme.colorScheme.primary : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
