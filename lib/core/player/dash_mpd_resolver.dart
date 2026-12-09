import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../network/http_client.dart';

class DashMpdTrack {
  final String label;
  final String url;
  final int bandwidth;

  const DashMpdTrack({
    required this.label,
    required this.url,
    required this.bandwidth,
  });
}

class DashMpdResolution {
  final String videoUrl;
  final String? audioUrl;
  final List<DashMpdTrack> tracks;

  const DashMpdResolution({
    required this.videoUrl,
    this.audioUrl,
    this.tracks = const [],
  });
}

/// 纯 Dart MPEG-DASH MPD 清单拆解器（提取分离音视频 BaseURL，避免旧版 Windows libmpv dashdec/libxml2 原生崩溃）
class DashMpdResolver {
  DashMpdResolver._();

  static final RegExp _mpdUrlRe = RegExp(
    r'(?:\.mpd(?:$|[?#&])|/(?:proxy/)?mpd(?:/|$|[?#&]))',
    caseSensitive: false,
  );

  static bool isDashMpdUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    return _mpdUrlRe.hasMatch(trimmed);
  }

  static String _decodeEntities(String raw) => raw
      .replaceAll('&amp;', '&')
      .replaceAll('&#038;', '&')
      .replaceAll('&#38;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'");

  static String? _extractBaseUrl(String block, Uri? manifestUri) {
    final m = RegExp(r'<BaseURL\b[^>]*>([\s\S]*?)</BaseURL>', caseSensitive: false).firstMatch(block);
    if (m == null) return null;
    var text = m.group(1)!.trim();
    final cdata = RegExp(r'^<!\[CDATA\[([\s\S]*?)\]\]>$').firstMatch(text);
    if (cdata != null) text = cdata.group(1)!.trim();
    final decoded = _decodeEntities(text).trim();
    if (decoded.isEmpty) return null;
    if (manifestUri != null && !decoded.startsWith('http://') && !decoded.startsWith('https://')) {
      return manifestUri.resolve(decoded).toString();
    }
    return decoded;
  }

  static String _attr(String attrs, String name) {
    final m = RegExp('\\b$name\\s*=\\s*["\']([^"\']*)["\']', caseSensitive: false).firstMatch(attrs);
    return m?.group(1)?.trim() ?? '';
  }

  static DashMpdResolution? parseMpdXml(String xmlText, {required String baseUrl}) {
    final manifestUri = Uri.tryParse(baseUrl);
    final adaptMatches = RegExp(
      r'<AdaptationSet\b([^>]*)>([\s\S]*?)</AdaptationSet>',
      caseSensitive: false,
    ).allMatches(xmlText);
    final videos = <DashMpdTrack>[];
    final audios = <DashMpdTrack>[];

    void classifyBlock(String adaptAttrs, String inner) {
      final adaptType = '${_attr(adaptAttrs, 'contentType')} ${_attr(adaptAttrs, 'mimeType')}'.toLowerCase();
      final compMatch = RegExp(r'<ContentComponent\b([^>]*)>', caseSensitive: false).firstMatch(inner);
      final compType = compMatch != null ? _attr(compMatch.group(1) ?? '', 'contentType').toLowerCase() : '';
      final adaptBase = _extractBaseUrl(inner, manifestUri);
      final reps = RegExp(r'<Representation\b([^>]*?)(?:/>|>([\s\S]*?)</Representation>)', caseSensitive: false).allMatches(inner);
      for (final rep in reps) {
        final rAttrs = rep.group(1) ?? '';
        final rInner = rep.group(2) ?? '';
        final url = _extractBaseUrl(rInner, manifestUri) ?? adaptBase;
        if (url == null || url.isEmpty) continue;
        final repMime = _attr(rAttrs, 'mimeType').toLowerCase();
        final typeHint = '$adaptType $compType $repMime';
        final bw = int.tryParse(_attr(rAttrs, 'bandwidth')) ?? 0;
        final h = int.tryParse(_attr(rAttrs, 'height')) ?? 0;
        final codecs = _attr(rAttrs, 'codecs').toLowerCase();
        final isAudio = typeHint.contains('audio') || (!typeHint.contains('video') && codecs.startsWith('mp4a'));
        if (isAudio) {
          audios.add(DashMpdTrack(label: '音频', url: url, bandwidth: bw));
        } else {
          final label = h > 0 ? '${h}P' : (bw > 0 ? '${(bw / 1000).round()}kbps' : 'DASH 默认');
          videos.add(DashMpdTrack(label: label, url: url, bandwidth: bw));
        }
      }
    }

    for (final a in adaptMatches) {
      classifyBlock(a.group(1) ?? '', a.group(2) ?? '');
    }
    if (videos.isEmpty) return null;
    videos.sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
    audios.sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
    return DashMpdResolution(
      videoUrl: videos.first.url,
      audioUrl: audios.isNotEmpty ? audios.first.url : null,
      tracks: videos,
    );
  }

  static Future<({String videoUrl, String? audioUrl, List<DashMpdTrack> tracks, bool blocked})> unwrapForPlayback(
    String mediaUrl, {
    String? existingAudioUrl,
    Map<String, String> headers = const {},
    Dio? dio,
    bool? isWindowsOverride,
  }) async {
    if (!isDashMpdUrl(mediaUrl)) {
      return (videoUrl: mediaUrl, audioUrl: existingAudioUrl, tracks: const <DashMpdTrack>[], blocked: false);
    }
    try {
      final client = dio ?? AppHttpClient.instance.directDio;
      final resp = await client.get<String>(
        mediaUrl,
        options: Options(
          responseType: ResponseType.plain,
          headers: headers.isNotEmpty ? headers : null,
          sendTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
        ),
      );
      final parsed = parseMpdXml(resp.data ?? '', baseUrl: mediaUrl);
      if (parsed != null && parsed.videoUrl.isNotEmpty) {
        return (
          videoUrl: parsed.videoUrl,
          audioUrl: (parsed.audioUrl != null && parsed.audioUrl!.isNotEmpty) ? parsed.audioUrl : existingAudioUrl,
          tracks: parsed.tracks,
          blocked: false,
        );
      }
    } catch (_) {}
    final isWin = isWindowsOverride ?? (!kIsWeb && Platform.isWindows);
    return (videoUrl: mediaUrl, audioUrl: existingAudioUrl, tracks: const <DashMpdTrack>[], blocked: isWin);
  }
}
