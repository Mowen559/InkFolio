import 'dart:convert';
import 'dart:io';
import '../kernel/contribution_registry.dart';
import 'lyric_plugin_provider.dart';
import 'lyrics/lyric_match_engine.dart';
import 'models/music_track.dart';

/// 音频伴生歌词与在线歌词匹配异步加载助手（从 AudioService 拆出以保持单文件精简）
class AudioLyricLoaderHelper {
  AudioLyricLoaderHelper._();

  static Future<void> loadLyricSource(
    String lyricRaw,
    Map<String, String>? headers, {
    required bool Function() isStillActive,
    required void Function(String lrcText, {String? sourceLabel}) onLoaded,
  }) async {
    final trimmed = lyricRaw.trim();
    if (trimmed.isEmpty) return;

    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      HttpClient? client;
      try {
        client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
        final req = await client.getUrl(Uri.parse(trimmed)).timeout(const Duration(seconds: 4));
        headers?.forEach((k, v) => req.headers.set(k, v));
        final res = await req.close().timeout(const Duration(seconds: 5));
        if (res.statusCode == 200) {
          final lrcText = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 6));
          if (isStillActive()) onLoaded(lrcText, sourceLabel: '源站附带歌词');
        }
      } catch (_) {} finally {
        client?.close(force: true);
      }
      return;
    }

    if (trimmed.startsWith('hiker://files/') || trimmed.startsWith('file://') || trimmed.startsWith('/')) {
      final lrcText = trimmed.startsWith('hiker://files/')
          ? await LyricPluginProvider.readLocalLyricFile(trimmed)
          : await LyricMatchEngine.readLrcFileWithEncodingFallback(trimmed);
      if (lrcText != null && isStillActive()) onLoaded(lrcText, sourceLabel: '本地歌词');
      return;
    }

    if (isStillActive()) onLoaded(trimmed, sourceLabel: '源站歌词');
  }

  static Future<void> fetchOnlineLyricFallback(
    AudioTrack track, {
    required String resolvedUrl,
    required Duration currentDuration,
    required bool Function() isStillActive,
    required void Function(String lrcText, {String? sourceLabel}) onLoaded,
  }) async {
    if (track.title.isEmpty || track.title == '未知音频' || track.isLive) return;
    if ((track.duration?.inSeconds ?? 0) <= 0 && currentDuration.inSeconds <= 0) {
      await Future.delayed(const Duration(milliseconds: 350));
      if (!isStillActive()) return;
    }
    final durationSec = currentDuration.inSeconds > 0
        ? currentDuration.inSeconds
        : ((track.duration?.inSeconds ?? 0) > 0 ? track.duration!.inSeconds : null);
    final resolverLyric = await _tryAuthorizedAudioResolverLyric(track);
    if (!isStillActive()) return;
    if (resolverLyric != null && resolverLyric.lyric.isNotEmpty) {
      onLoaded(resolverLyric.lyric, sourceLabel: resolverLyric.sourceLabel);
      return;
    }
    try {
      final outcome = await LyricMatchEngine.instance.autoMatch(
        title: track.title,
        artist: track.artist,
        album: track.album,
        durationSec: durationSec,
        mediaUrl: resolvedUrl,
        isAudiobook: track.effectiveIsAudiobook,
      );
      if (isStillActive() && outcome.matched && outcome.lyric.isNotEmpty) {
        onLoaded(outcome.lyric, sourceLabel: outcome.sourceLabel);
      }
    } catch (_) {}
  }

  /// 携带 DeepApp 解析上下文时，静默尝试已授权 `audio-resolver`（如洛雪源）的 `lyric` 动作
  static Future<({String lyric, String sourceLabel})?> _tryAuthorizedAudioResolverLyric(
    AudioTrack track,
  ) async {
    final pageParams = track.pageParams;
    if (pageParams == null) return null;
    final appId = '${pageParams['__dslAppId'] ?? ''}'.trim();
    final rawParams = pageParams['__dslResolvePlayParams'];
    if (appId.isEmpty || rawParams is! Map) return null;

    final providers = ContributionRegistry.instance.providers.listByRole('audio-resolver', onlyEnabled: true);
    if (providers.isEmpty) return null;

    final invokeParams = <String, dynamic>{
      ...Map<String, dynamic>.from(rawParams),
      'action': 'lyric',
      'callerAppId': appId,
      if ('${rawParams['title'] ?? ''}'.trim().isEmpty) 'title': track.title,
      if ('${rawParams['artist'] ?? ''}'.trim().isEmpty) 'artist': track.artist,
    };

    for (final p in providers) {
      if (p.customInvoker == null) continue;
      try {
        final raw = await p.customInvoker!(invokeParams).timeout(const Duration(seconds: 3));
        if (raw is Map) {
          final lrc = '${raw['lyric'] ?? ''}'.trim();
          if (lrc.isNotEmpty) {
            final srcTitle = '${raw['sourceTitle'] ?? ''}'.trim();
            return (
              lyric: lrc,
              sourceLabel: srcTitle.isNotEmpty ? '$srcTitle 歌词' : '音源歌词',
            );
          }
        }
      } catch (_) {}
    }
    return null;
  }
}
