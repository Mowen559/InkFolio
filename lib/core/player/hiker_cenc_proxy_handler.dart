import 'dart:io';
import '../engine/bridge/engine_filesystem_bridge.dart';
import 'streaming/cenc_range_proxy_service.dart';

/// 兼容历史海阔 `startProxyServer` CENC 路由与本地弹幕缓存的薄门面；
/// 核心 CENC 流式 Range 解密能力已下沉至协议无关的 [CencRangeProxyService]。
class HikerCencProxyHandler {
  HikerCencProxyHandler._();

  static String decodeUrlParam(String raw) => CencRangeProxyService.decodeUrlParam(raw);

  static void clearCache() => CencRangeProxyService.clearCache();

  static Future<void> handleCencVideo(HttpRequest request, HttpClient upstreamClient) =>
      CencRangeProxyService.handleRequest(request, upstreamClient);

  static Future<void> prefetchProxyUrl(String rawUrl) => CencRangeProxyService.prefetchUrl(rawUrl);

  static Future<void> handleDanmaku(HttpRequest request) async {
    final vid = (request.uri.queryParameters['dm'] ?? '').replaceAll(RegExp(r'[^0-9A-Za-z_]'), '');
    if (vid.isEmpty) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    final file = EngineFileSystemBridge.resolveReadableHikerFile('hiker://files/_cache/rgdm_$vid.json');
    request.response.headers.set('Access-Control-Allow-Origin', '*');
    request.response.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
    if (file != null && file.existsSync()) {
      request.response.statusCode = HttpStatus.ok;
      request.response.write(file.readAsStringSync());
    } else {
      request.response.statusCode = HttpStatus.ok;
      request.response.write('{"list":[]}');
    }
    await request.response.close();
  }
}
