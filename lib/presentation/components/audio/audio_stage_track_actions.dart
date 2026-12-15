import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/audio/audio_service.dart';
import '../../../core/database/app_database.dart';
import '../../../core/download/download_service.dart';
import '../../../core/dsl/dsl_detail_uri_codec.dart';
import '../../../core/player/models/audio_metadata_cleaner.dart';
import '../../pages/reader/reader_offline_actions.dart';
import '../../kernel/kernel_slot_bar.dart';
import '../tv_focusable_card.dart';

/// 音频大舞台单曲收藏与离线缓存辅助逻辑
class AudioStageFavoriteHelper {
  AudioStageFavoriteHelper._();

  static String resolveFavoriteId(AudioTrack track) {
    final appId = '${track.pageParams?['__dslAppId'] ?? ''}'.trim();
    final resolveParams = track.pageParams?['__dslResolvePlayParams'] is Map
        ? Map<String, dynamic>.from(track.pageParams!['__dslResolvePlayParams'] as Map)
        : const <String, dynamic>{};
    final detail = track.detailUrl?.trim() ?? '';
    if (appId.isNotEmpty) {
      final parsed = DslDetailUriCodec.parseDetailUri(detail);
      final built = DslDetailUriCodec.buildDetailUri(appId, {
        ...?parsed?.routeParams,
        ...resolveParams,
        'title': track.title,
        if (track.artist.trim().isNotEmpty && track.artist != '未知歌手') 'artist': track.artist.trim(),
        'mediaType': 'audio',
      });
      if (built.isNotEmpty) return built;
    }
    if (detail.isNotEmpty) return detail;
    final raw = 'audio_fav_${track.ruleTitle ?? 'music'}_${track.title}_${track.artist}';
    return raw.replaceAll(RegExp(r'\s+'), '_');
  }

  static Future<bool> isFavorited(AudioTrack track) async {
    if (!AppDatabase.instance.isDatabaseOpen) return false;
    try {
      return await AppDatabase.instance.isFavorite(resolveFavoriteId(track));
    } catch (_) {
      return false;
    }
  }

  static Future<bool> toggleFavorite(AudioTrack track) async {
    if (!AppDatabase.instance.isDatabaseOpen) return false;
    final favId = resolveFavoriteId(track);
    if (await AppDatabase.instance.isFavorite(favId)) {
      await AppDatabase.instance.removeFavorite(favId);
      return false;
    }
    final cleanTitle = AudioMetadataCleaner.cleanTitle(
      track.title,
      fallbackTitle: track.artist != '未知歌手' ? track.artist : track.ruleTitle,
    );
    final hasArtist = track.artist.trim().isNotEmpty &&
        track.artist != '未知歌手' &&
        track.artist != track.ruleTitle;
    final favTitle = hasArtist ? '$cleanTitle - ${track.artist.trim()}' : cleanTitle;
    await AppDatabase.instance.addFavorite(
      id: favId,
      ruleTitle: track.ruleTitle ?? '音乐',
      title: favTitle,
      detailUrl: favId,
      picUrl: track.coverUrl,
    );
    return true;
  }
}

/// 进度条右上角的快捷「收藏」与「下载」按钮组
class AudioStageTrackActions extends StatefulWidget {
  final AudioTrack track;

  const AudioStageTrackActions({super.key, required this.track});

  @override
  State<AudioStageTrackActions> createState() => _AudioStageTrackActionsState();
}

class _AudioStageTrackActionsState extends State<AudioStageTrackActions> {
  bool _isFav = false;
  bool _isDownloaded = false;

  @override
  void initState() {
    super.initState();
    unawaited(_syncStates());
  }

  @override
  void didUpdateWidget(covariant AudioStageTrackActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track.id != widget.track.id ||
        oldWidget.track.detailUrl != widget.track.detailUrl ||
        oldWidget.track.url != widget.track.url) {
      unawaited(_syncStates());
    }
  }

  Future<void> _syncStates() async {
    if (!AppDatabase.instance.isDatabaseOpen) return;
    final fav = await AudioStageFavoriteHelper.isFavorited(widget.track);
    bool cached = false;
    try {
      final task = await DownloadService.instance.findMatchingTask(
        seriesTitle: widget.track.album ?? widget.track.artist,
        episodeTitle: widget.track.title,
        url: widget.track.url,
      );
      cached = task != null && task['status'] == 'completed';
    } catch (_) {}
    if (mounted) {
      setState(() {
        _isFav = fav;
        _isDownloaded = cached;
      });
    }
  }

  Future<void> _onToggleFavorite() async {
    final next = await AudioStageFavoriteHelper.toggleFavorite(widget.track);
    if (!mounted) return;
    setState(() => _isFav = next);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(next ? '已加入收藏' : '已取消收藏'),
        duration: const Duration(milliseconds: 1200),
      ),
    );
  }

  Future<void> _onDownload() async {
    await ReaderOfflineActions.cacheAudioTrack(context, widget.track);
    if (mounted) unawaited(_syncStates());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final compactSlots = MediaQuery.sizeOf(context).width < 360;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        KernelSlotBar(
          slotName: 'player.controlBar',
          evalContext: const {'mediaType': 'audio'},
          foregroundColor: theme.colorScheme.primary,
          compactIconOnly: compactSlots,
        ),
        Tooltip(
          message: _isFav ? '取消收藏' : '收藏',
          child: TvFocusable(
            key: const Key('audio_stage_favorite_button'),
            borderRadius: BorderRadius.circular(18),
            scaleMultiplier: 1.12,
            onTap: _onToggleFavorite,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Icon(
                _isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                size: 20,
                color: _isFav ? const Color(0xFFEF4444) : theme.hintColor,
              ),
            ),
          ),
        ),
        const SizedBox(width: 2),
        Tooltip(
          message: _isDownloaded ? '已离线缓存' : '下载缓存',
          child: TvFocusable(
            key: const Key('audio_stage_download_button'),
            borderRadius: BorderRadius.circular(18),
            scaleMultiplier: 1.12,
            onTap: _onDownload,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Icon(
                _isDownloaded ? Icons.download_done_rounded : Icons.download_outlined,
                size: 20,
                color: _isDownloaded ? theme.colorScheme.primary : theme.hintColor,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
