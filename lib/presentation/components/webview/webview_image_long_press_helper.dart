import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../../core/auth/cloud_auth_profile_helper.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/device/tv_edition_profile.dart';

/// 手机端 / 全端 WebView 长按图片共享操作助手（查看链接、复制、保存至相册/本地、设为头像、打开原图）
class WebviewImageLongPressHelper {
  WebviewImageLongPressHelper._();

  static const MethodChannel _mediaStoreChannel = MethodChannel('deepcloud/media_store');
  static const int maxImageBytes = 25 * 1024 * 1024;
  static const String _defaultUa =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(Uint8List bytes, String filename, String mimeType)?
      debugAndroidSaveOverride;

  /// 从 `InAppWebViewHitTestResult` 中提取有效图片地址（仅图片/图文锚点）
  static String? extractImageUrl(InAppWebViewHitTestResult hit) {
    final type = hit.type;
    if (type != InAppWebViewHitTestResultType.IMAGE_TYPE &&
        type != InAppWebViewHitTestResultType.SRC_IMAGE_ANCHOR_TYPE) {
      return null;
    }
    final raw = (hit.extra ?? '').trim();
    if (raw.isEmpty) return null;
    final lower = raw.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://') || lower.startsWith('data:image/')) {
      return raw;
    }
    return null;
  }

  /// 解析 `data:image/...;base64,...` 图片字节与扩展名
  static ({Uint8List bytes, String mimeType, String ext})? decodeDataImage(String dataUrl) {
    final match = RegExp(r'^data:(image/[a-zA-Z0-9.+-]+);base64,(.+)$', dotAll: true).firstMatch(dataUrl.trim());
    if (match == null) return null;
    final mime = match.group(1)!.toLowerCase();
    final b64 = match.group(2)!.replaceAll(RegExp(r'\s+'), '');
    try {
      final bytes = base64Decode(b64);
      final ext = switch (mime) {
        'image/png' => 'png',
        'image/webp' => 'webp',
        'image/gif' => 'gif',
        'image/svg+xml' => 'svg',
        _ => 'jpg',
      };
      return (bytes: Uint8List.fromList(bytes), mimeType: mime, ext: ext);
    } catch (_) {
      return null;
    }
  }

  /// 绑定至 `InAppWebView.onLongPressHitTestResult` 的统一入口
  static Future<void> handleHitTest(
    BuildContext context,
    InAppWebViewController controller,
    InAppWebViewHitTestResult hit,
  ) async {
    final imageUrl = extractImageUrl(hit);
    if (imageUrl == null || !context.mounted) return;
    final pageUrl = (await controller.getUrl())?.toString() ?? '';
    String cookie = '';
    if (pageUrl.startsWith('http')) {
      try {
        final cookies = await CookieManager.instance().getCookies(url: WebUri(pageUrl));
        cookie = cookies.map((c) => '${c.name}=${c.value}').join('; ');
      } catch (_) {}
    }
    if (!context.mounted) return;
    await showImageActionSheet(
      context,
      imageUrl: imageUrl,
      referer: pageUrl,
      cookie: cookie,
      onOpenOriginal: (url) => controller.loadUrl(urlRequest: URLRequest(url: WebUri(url))),
    );
  }

  /// 展示图片长按底部操作面板
  static Future<void> showImageActionSheet(
    BuildContext context, {
    required String imageUrl,
    String referer = '',
    String cookie = '',
    void Function(String url)? onOpenOriginal,
  }) async {
    final isDataImg = imageUrl.toLowerCase().startsWith('data:image/');
    final canSetAvatar = !isDataImg && CloudUserProfile.isSafeAvatarUrl(imageUrl);
    final reqHeaders = <String, String>{
      'User-Agent': _defaultUa,
      if (referer.isNotEmpty) 'Referer': referer,
      if (cookie.isNotEmpty) 'Cookie': cookie,
    };

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        final cs = Theme.of(sheetCtx).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: cs.onSurface.withAlpha(55),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: 60,
                        height: 60,
                        child: _buildPreview(imageUrl, reqHeaders, cs),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('图片操作', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 4),
                          SelectableText(
                            isDataImg ? '内嵌 Base64 图片' : imageUrl,
                            maxLines: 3,
                            style: TextStyle(fontSize: 12, color: cs.onSurface.withAlpha(175)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.copy_rounded),
                  title: const Text('复制图片链接'),
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: imageUrl));
                    if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                    if (context.mounted) _toast(context, '已复制图片链接');
                  },
                ),
                if (TvEditionProfile.enableMediaStoreImageActions)
                  ListTile(
                    leading: const Icon(Icons.download_rounded),
                    title: const Text('保存图片'),
                    subtitle: Text(
                      !kIsWeb && Platform.isAndroid ? '保存至相册 Pictures/墨海云笈' : '保存至本地图片目录',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    onTap: () async {
                      Navigator.pop(sheetCtx);
                      final res = await downloadAndSaveImage(imageUrl, headers: reqHeaders);
                      if (context.mounted) _toast(context, res.message, isError: !res.ok);
                    },
                  ),
                if (TvEditionProfile.enableMediaStoreImageActions)
                  ListTile(
                    leading: Icon(Icons.account_circle_outlined, color: canSetAvatar ? null : cs.onSurface.withAlpha(90)),
                    title: const Text('设为头像'),
                    subtitle: Text(
                      canSetAvatar ? '更新当前登录账号头像' : '仅支持网络图片链接设为头像',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    enabled: canSetAvatar,
                    onTap: !canSetAvatar
                        ? null
                        : () async {
                            Navigator.pop(sheetCtx);
                            final res = await setAsUserAvatar(imageUrl);
                            if (context.mounted) _toast(context, res.message, isError: !res.ok);
                          },
                  ),
                if (!isDataImg && onOpenOriginal != null)
                  ListTile(
                    leading: const Icon(Icons.open_in_new_rounded),
                    title: const Text('查看原图'),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      onOpenOriginal(imageUrl);
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  static Widget _buildPreview(String url, Map<String, String> headers, ColorScheme cs) {
    if (url.toLowerCase().startsWith('data:image/')) {
      final decoded = decodeDataImage(url);
      if (decoded != null) return Image.memory(decoded.bytes, fit: BoxFit.cover);
      return ColoredBox(color: cs.surfaceContainerHighest, child: const Icon(Icons.broken_image_outlined));
    }
    return Image.network(
      url,
      headers: headers,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => ColoredBox(
        color: cs.surfaceContainerHighest,
        child: const Icon(Icons.image_outlined),
      ),
    );
  }

  /// 下载并保存图片（支持 Base64 data URL 与带请求头的 HTTP 图片，上限 25MB）
  static Future<({bool ok, String message})> downloadAndSaveImage(
    String imageUrl, {
    Map<String, String> headers = const {},
    Dio? dio,
    Directory? fallbackDirOverride,
  }) async {
    try {
      Uint8List bytes;
      String mime = 'image/jpeg';
      String ext = 'jpg';
      if (imageUrl.toLowerCase().startsWith('data:image/')) {
        final decoded = decodeDataImage(imageUrl);
        if (decoded == null) return (ok: false, message: 'Base64 图片解析失败');
        bytes = decoded.bytes;
        mime = decoded.mimeType;
        ext = decoded.ext;
      } else {
        final client = dio ?? Dio();
        try {
          final resp = await client.get<ResponseBody>(
            imageUrl,
            options: Options(
              responseType: ResponseType.stream,
              headers: headers,
              sendTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 25),
              validateStatus: (s) => s != null && s >= 200 && s < 400,
            ),
          );
          final body = resp.data;
          if (body == null) return (ok: false, message: '图片响应为空');
          final acc = <int>[];
          await for (final chunk in body.stream) {
            if (acc.length + chunk.length > maxImageBytes) {
              return (ok: false, message: '图片超过 25MB 上限，已中止下载');
            }
            acc.addAll(chunk);
          }
          bytes = Uint8List.fromList(acc);
          final ct = (resp.headers.value('content-type') ?? '').toLowerCase();
          if (ct.contains('png')) {
            mime = 'image/png';
            ext = 'png';
          } else if (ct.contains('webp')) {
            mime = 'image/webp';
            ext = 'webp';
          } else if (ct.contains('gif')) {
            mime = 'image/gif';
            ext = 'gif';
          }
        } finally {
          if (dio == null) client.close(force: true);
        }
      }
      if (bytes.isEmpty) return (ok: false, message: '图片内容为空');
      final filename = 'inkfolio_${DateTime.now().millisecondsSinceEpoch}.$ext';

      if (debugAndroidSaveOverride != null || (!kIsWeb && Platform.isAndroid)) {
        final res = debugAndroidSaveOverride != null
            ? await debugAndroidSaveOverride!(bytes, filename, mime)
            : Map<String, dynamic>.from(
                await _mediaStoreChannel.invokeMethod('saveImage', {
                  'bytes': bytes,
                  'filename': filename,
                  'mimeType': mime,
                }) as Map,
              );
        if (res['ok'] == true) return (ok: true, message: '已保存至相册：${res['path']}');
        return (ok: false, message: '${res['error'] ?? '保存相册失败'}');
      }

      final baseDir = fallbackDirOverride ?? await getApplicationDocumentsDirectory();
      final outDir = Directory(p.join(baseDir.path, 'Pictures', '墨海云笈'));
      if (!await outDir.exists()) await outDir.create(recursive: true);
      final outFile = File(p.join(outDir.path, filename));
      await outFile.writeAsBytes(bytes, flush: true);
      return (ok: true, message: '已保存图片：${outFile.path}');
    } catch (e) {
      return (ok: false, message: '保存图片失败：$e');
    }
  }

  /// 将合法网络图片设为当前登录账户头像（保留既有昵称与个人资料）
  static Future<({bool ok, String message})> setAsUserAvatar(String imageUrl) async {
    if (!CloudUserProfile.isSafeAvatarUrl(imageUrl)) {
      return (ok: false, message: '仅支持有效的 http/https 图片链接设为头像');
    }
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) {
      return (ok: false, message: '请先在「系统设置 → 账号」登录后再设为头像');
    }
    final name = (auth.username ?? '').trim();
    if (name.isEmpty) {
      return (ok: false, message: '当前账号缺少用户名信息，请前往个人资料页设置');
    }
    final ok = await auth.updateUserProfile(
      username: name,
      avatar: imageUrl,
      gender: auth.gender,
      age: auth.age,
      qq: auth.qq,
      bio: auth.bio,
    );
    if (ok) return (ok: true, message: '已将该图片设为头像');
    return (ok: false, message: auth.lastError ?? '设置头像失败');
  }

  static void _toast(BuildContext context, String msg, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: isError ? Colors.red.shade700 : null),
    );
  }
}
