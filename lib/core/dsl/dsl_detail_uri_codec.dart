import 'dart:convert';
import '../../domain/models/rule.dart';

/// 规范化的 DeepApp 详情路由引用（承载 `deepapp://<appId>/<page>?...` 双向编解码）
class DslDetailRef {
  final String appId;
  final String page;
  final Map<String, dynamic> routeParams;

  const DslDetailRef({
    required this.appId,
    this.page = 'detail',
    this.routeParams = const {},
  });
}

/// DeepApp 详情协议 (`deepapp://`) 纯逻辑编解码器与参数解包工具
class DslDetailUriCodec {
  DslDetailUriCodec._();

  static const String scheme = 'deepapp';
  static const List<String> canonicalQueryKeys = [
    'sourceId',
    'id',
    'sourceType',
    'apiBase',
    'detailUrl',
    'mediaType',
    'kwRid',
    'wyId',
    'artist',
  ];

  static String str(dynamic value) => value == null ? '' : value.toString().trim();

  /// 规范化 DeepApp 主机标识：优先从 `deepapp://` 规则地址提取，剥离 `group:` 前缀与非法冒号，防止 `Uri(host: ...)` 误判为 IPv6
  static String canonicalAppId(String rawAppId, {String? ruleUrl}) {
    final fromUrl = parseDetailUri(ruleUrl);
    var id = (fromUrl?.appId ?? rawAppId).trim();
    if (id.contains(':')) {
      id = id.split(':').last.trim();
    }
    return id.replaceAll(':', '').trim();
  }

  /// 构建稳定的 `deepapp://<appId>/detail?...` 主键 URI（收藏、历史、单集断点共用同一身份）
  static String buildDetailUri(String appId, Map<String, dynamic> rawParams) {
    final cleanAppId = canonicalAppId(appId);
    if (cleanAppId.isEmpty) return '';
    final merged = unwrapRouteParams(rawParams);
    final query = <String, String>{};
    for (final k in canonicalQueryKeys) {
      final v = str(merged[k]);
      if (v.isNotEmpty) query[k] = v;
    }
    if (query.isEmpty) {
      final title = str(merged['title']);
      if (title.isEmpty) return '';
      query['title'] = title;
    }
    return Uri(scheme: scheme, host: cleanAppId, path: '/detail', queryParameters: query).toString();
  }

  /// 解析 `deepapp://<appId>/<page>?...` URI；非 DeepApp 协议返回 null
  static DslDetailRef? parseDetailUri(String? rawUrl) {
    final trimmed = (rawUrl ?? '').trim();
    if (!trimmed.startsWith('$scheme://')) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.trim().isEmpty) return null;
    final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final page = segs.isNotEmpty ? segs.first : 'detail';
    final params = <String, dynamic>{};
    uri.queryParameters.forEach((k, v) {
      if (v.trim().isNotEmpty) params[k] = v.trim();
    });
    return DslDetailRef(appId: uri.host.trim(), page: page, routeParams: params);
  }

  /// 拆解可能嵌套了 `deepapp://` 的路由参数，防止旧版壳传入 `deepapp://` 时二次套娃
  static Map<String, dynamic> unwrapRouteParams(Map<String, dynamic> raw) {
    final out = <String, dynamic>{};
    final nested = parseDetailUri(str(raw['detailUrl']).isNotEmpty ? str(raw['detailUrl']) : str(raw['url']));
    if (nested != null) out.addAll(nested.routeParams);
    for (final entry in raw.entries) {
      final val = str(entry.value);
      if (val.isEmpty) continue;
      if ((entry.key == 'detailUrl' || entry.key == 'url' || entry.key == 'id') && val.startsWith('$scheme://')) {
        continue;
      }
      out[entry.key] = val;
    }
    final itemApiBase = str(raw['itemApiBase']);
    if (itemApiBase.isNotEmpty) out['apiBase'] = itemApiBase;
    if (str(out['detailUrl']).isEmpty && str(raw['url']).isNotEmpty && !str(raw['url']).startsWith('$scheme://')) {
      out['detailUrl'] = str(raw['url']);
    }
    return out;
  }

  /// 从收藏或历史行还原 DeepApp 详情引用（兼容 `deepapp://`、`extra_json.__dslRoute`、`source_url` 与 `DeepApp` 规则）
  static DslDetailRef? resolveDetailRef({
    String? detailUrl,
    String? sourceUrl,
    Map<String, dynamic>? extra,
    HikerRule? matchedRule,
    String? title,
    String? cover,
  }) {
    final base = parseDetailUri(detailUrl);
    final merged = <String, dynamic>{if (base != null) ...base.routeParams};
    var appId = base?.appId ?? '';
    var page = base?.page ?? 'detail';

    final detailExtra = extra?['detailExtra'] is Map ? Map<String, dynamic>.from(extra!['detailExtra'] as Map) : null;
    final storedRoute = detailExtra?['__dslRoute'] ?? extra?['__dslRoute'] ?? extra?['dslRoute'];
    if (storedRoute is Map) {
      for (final e in storedRoute.entries) {
        final v = str(e.value);
        if (v.isNotEmpty && str(merged[e.key.toString()]).isEmpty) merged[e.key.toString()] = v;
      }
    }
    if (appId.isEmpty) {
      appId = str(detailExtra?['__dslAppId'] ?? extra?['__dslAppId'] ?? extra?['dslAppId']);
      final storedPage = str(detailExtra?['__dslPage'] ?? extra?['__dslPage']);
      if (storedPage.isNotEmpty) page = storedPage;
    }
    if (appId.isEmpty && (sourceUrl ?? '').trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(sourceUrl!.trim());
        if (decoded is Map && decoded['engine'] == 'deep-dsl-v1') {
          appId = str(decoded['appId']);
          if (decoded['route'] is Map) {
            for (final e in (decoded['route'] as Map).entries) {
              final v = str(e.value);
              if (v.isNotEmpty && str(merged[e.key.toString()]).isEmpty) merged[e.key.toString()] = v;
            }
          }
        }
      } catch (_) {}
    }
    if (appId.isEmpty && matchedRule != null && matchedRule.isDeepApp) {
      appId = canonicalAppId(matchedRule.id, ruleUrl: matchedRule.url);
      final rawDetail = (detailUrl ?? '').trim();
      if (rawDetail.isNotEmpty && str(merged['detailUrl']).isEmpty) merged['detailUrl'] = rawDetail;
    }
    appId = canonicalAppId(appId);
    if (appId.isEmpty) return null;

    if (str(merged['title']).isEmpty && (title ?? '').trim().isNotEmpty) merged['title'] = title!.trim();
    if (str(merged['cover']).isEmpty && (cover ?? '').trim().isNotEmpty) merged['cover'] = cover!.trim();
    return DslDetailRef(appId: appId, page: page, routeParams: merged);
  }
}
