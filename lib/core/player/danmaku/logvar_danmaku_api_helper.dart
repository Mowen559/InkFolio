import 'dart:convert';
import 'package:dio/dio.dart';

/// LogVar (`danmu_api`) / 弹弹play `/api/v2/...` 与 Weeblify 网关统一协议辅助器
class LogVarDanmakuApiHelper {
  LogVarDanmakuApiHelper._();

  /// 归一化用户粘贴的弹幕接口基地址（去除尾斜杠与已附带的 `/api/v2` 后缀）
  static String normalizeBaseUrl(String rawUrl) {
    var clean = rawUrl.trim();
    while (clean.endsWith('/')) {
      clean = clean.substring(0, clean.length - 1);
    }
    clean = clean.replaceFirst(RegExp(r'/api/v2(?:/.*)?$', caseSensitive: false), '');
    while (clean.endsWith('/')) {
      clean = clean.substring(0, clean.length - 1);
    }
    return clean;
  }

  /// 判定是否为 Weeblify 转发网关协议（使用 `/ddp/v1?path=/v2/...`）
  static bool isWeeblifyGateway(String rawBaseUrl) {
    final lower = rawBaseUrl.trim().toLowerCase();
    return lower.contains('weeblify.app') || lower.contains('/ddp/v1');
  }

  /// 按目标基地址协议自动构建完整请求 URL（自动适配 Weeblify 与 LogVar/DDP 直连）
  static String buildEndpointUrl({
    required String baseUrl,
    required String apiPath,
    Map<String, String> query = const {},
  }) {
    final normBase = normalizeBaseUrl(baseUrl);
    final searchParams = query.entries
        .where((e) => e.value.isNotEmpty)
        .map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
        .join('&');
    final strippedApi = apiPath.replaceFirst(RegExp(r'^/api(?=/v\d)', caseSensitive: false), '');
    final withoutV2 = strippedApi.replaceFirst(RegExp(r'^/v2(?=/|$)', caseSensitive: false), '');
    final normalizedSubPath = withoutV2.startsWith('/') ? withoutV2 : '/$withoutV2';
    final fullSubPath = searchParams.isNotEmpty ? '$normalizedSubPath?$searchParams' : normalizedSubPath;

    if (isWeeblifyGateway(normBase)) {
      final ddpPath = '/v2$fullSubPath';
      return '$normBase/ddp/v1?path=${Uri.encodeComponent(ddpPath)}';
    }
    return '$normBase/api/v2$fullSubPath';
  }

  /// 校验返回体是否为有效的弹弹play/LogVar 检索 JSON（含 `animes` 数组或明确错误码）
  static ({bool ok, String note}) classifyProbeResponse({
    required int statusCode,
    required String body,
    required int elapsedMs,
  }) {
    if (statusCode == 401) return (ok: false, note: 'Token无效 (401)');
    if (statusCode == 403) return (ok: false, note: '拒绝访问 (403)');
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        if (statusCode == 200 && decoded['animes'] is List) {
          return (ok: true, note: '${elapsedMs}ms 可用');
        }
        final errCode = decoded['errorCode'];
        if (errCode == 401 || errCode == 1003) {
          return (ok: false, note: 'Token无效/无权限');
        }
      }
    } catch (_) {}
    if (statusCode >= 200 && statusCode < 400) {
      return (ok: false, note: '非标准弹幕接口');
    }
    return (ok: false, note: 'HTTP $statusCode');
  }

  /// 在「源管理」中探测 `danmaku_api` 条目是否可用（校验 `200 + animes`）
  static Future<String> probeEndpointNote(String rawBaseUrl, {required Dio dio}) async {
    final norm = normalizeBaseUrl(rawBaseUrl);
    if (!norm.startsWith('http://') && !norm.startsWith('https://')) return '无效地址';
    final url = buildEndpointUrl(
      baseUrl: norm,
      apiPath: '/search/episodes',
      query: const {'anime': '海贼王'},
    );
    final sw = Stopwatch()..start();
    try {
      final resp = await dio.get<String>(
        url,
        options: Options(
          sendTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 4),
          validateStatus: (_) => true,
        ),
      );
      sw.stop();
      return classifyProbeResponse(
        statusCode: resp.statusCode ?? 0,
        body: resp.data ?? '',
        elapsedMs: sw.elapsedMilliseconds,
      ).note;
    } catch (_) {
      return '连接超时';
    }
  }
}
