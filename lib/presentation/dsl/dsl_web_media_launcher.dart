import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../presentation/components/webview/embedded_webview_config.dart';
import '../../core/player/player_launch_guard.dart';
import '../../core/router/hiker_action_parser.dart';
import '../../core/router/hiker_media_router.dart';

/// 浏览器 WebEmbed 捕获流媒体直通原生播放器辅助（支持 Master M3U8 最高带宽挑流）
class DslWebMediaLauncher {
  DslWebMediaLauncher._();

  static Future<void> openDetectedMedia(
    BuildContext context, {
    required String url,
    Map<String, String> headers = const {},
    String title = '网页媒体',
    Dio? dio,
  }) async {
    final cleanUrl = url.trim();
    if (cleanUrl.isEmpty || !context.mounted) return;
    var finalUrl = cleanUrl;
    if (cleanUrl.toLowerCase().contains('.m3u8')) {
      try {
        final client = dio ?? Dio(BaseOptions(connectTimeout: const Duration(seconds: 6), receiveTimeout: const Duration(seconds: 6)));
        final res = await client.get<String>(
          cleanUrl,
          options: Options(headers: headers.isEmpty ? null : headers, responseType: ResponseType.plain),
        );
        final body = res.data ?? '';
        if (body.contains('#EXT-X-STREAM-INF')) {
          finalUrl = SniffedMediaPool.selectHighestBandwidthVariant(body, cleanUrl, headers: headers);
        }
      } catch (_) {}
    }
    if (!context.mounted) return;

    final lower = finalUrl.toLowerCase();
    final isAudio = RegExp(r'\.(?:mp3|ogg|m4a|aac|flac)(?:$|[?#&])').hasMatch(lower);
    final packedUrl = headers.isNotEmpty ? '$finalUrl{${jsonEncode(headers)}}' : finalUrl;
    final nav = HikerNavigation(
      kind: isAudio ? HikerNavKind.audio : HikerNavKind.video,
      url: packedUrl,
    );
    HikerMediaRouter.open(
      context,
      nav,
      title: title,
      ruleTitle: 'dsl_browser',
      onVideo: (videoUrl, videoTitle) {
        PlayerLaunchGuard.pushNamedVideoPlayer(
          context,
          arguments: <String, dynamic>{
            'videoUrl': videoUrl,
            'title': videoTitle,
            'ruleTitle': 'dsl_browser',
          },
        );
      },
    );
  }
}
