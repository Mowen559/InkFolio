import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';

/// 海阔视界图片 URL 与防盗链 Header 解析模型
class HikerImageUrl {
  final String url;
  final Map<String, String>? headers;

  const HikerImageUrl({required this.url, this.headers});

  /// 解析海阔视界图片协议 (如 url@Referer=https://xxx 或 url@Headers={...})
  static HikerImageUrl parse(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) {
      return const HikerImageUrl(url: '');
    }

    final trimmed = rawUrl.trim();
    final atIdx = trimmed.indexOf('@');
    if (atIdx == -1) {
      return HikerImageUrl(url: trimmed);
    }

    final cleanUrl = trimmed.substring(0, atIdx).trim();
    final headerStr = trimmed.substring(atIdx + 1).trim();
    final headers = <String, String>{};

    if (headerStr.toLowerCase().startsWith('headers=')) {
      try {
        final jsonStr = headerStr.substring(8);
        final decoded = jsonDecode(jsonStr);
        if (decoded is Map) {
          decoded.forEach((k, v) => headers[k.toString()] = v.toString());
        }
      } catch (_) {}
    } else {
      final pairs = headerStr.split('&');
      for (final pair in pairs) {
        final eqIdx = pair.indexOf('=');
        if (eqIdx != -1) {
          final k = pair.substring(0, eqIdx).trim();
          final v = pair.substring(eqIdx + 1).trim();
          if (v.isNotEmpty) {
            headers[k] = v;
          }
        }
      }
    }

    return HikerImageUrl(
      url: cleanUrl,
      headers: headers.isNotEmpty ? headers : null,
    );
  }
}

/// 海阔视界通用网络图片组件 (HikerImage)
/// 具备：自动剥离 @Referer / @Headers 防盗链参数、优雅占位与静默错误 Fallback
class HikerImage extends StatelessWidget {
  final String? imageUrl;
  final BoxFit fit;
  final double? width;
  final double? height;
  final BorderRadius? borderRadius;
  final Widget? placeholder;
  final Widget? errorWidget;

  const HikerImage({
    super.key,
    required this.imageUrl,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.borderRadius,
    this.placeholder,
    this.errorWidget,
  });

  @override
  Widget build(BuildContext context) {
    final parsed = HikerImageUrl.parse(imageUrl);

    if (parsed.url.isEmpty || parsed.url.startsWith('hiker://images/null')) {
      return _buildFallback(context);
    }

    Widget imageWidget = CachedNetworkImage(
      imageUrl: parsed.url,
      httpHeaders: parsed.headers,
      fit: fit,
      width: width,
      height: height,
      placeholder: (ctx, url) =>
          placeholder ??
          Container(
            color: Theme.of(context).colorScheme.surfaceVariant.withOpacity(0.3),
            child: const Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ),
      errorWidget: (ctx, url, error) =>
          errorWidget ?? _buildFallback(context),
    );

    if (borderRadius != null) {
      imageWidget = ClipRRect(
        borderRadius: borderRadius!,
        child: imageWidget,
      );
    }

    return imageWidget;
  }

  Widget _buildFallback(BuildContext context) {
    return Container(
      width: width,
      height: height,
      color: Theme.of(context).colorScheme.surfaceVariant.withOpacity(0.3),
      child: Icon(
        Icons.movie_outlined,
        color: Theme.of(context).hintColor.withOpacity(0.4),
        size: 28,
      ),
    );
  }
}
