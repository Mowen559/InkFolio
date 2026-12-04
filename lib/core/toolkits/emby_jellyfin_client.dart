import 'dart:convert';
import 'package:dio/dio.dart';
import 'dsl_resource_source_store.dart';
import 'local_credential_vault_service.dart';
import 'toolkit_models.dart';

/// Emby / Jellyfin / 飞牛影视 (fnOS 兼容协议) 纯白盒 REST 客户端适配器
class EmbyJellyfinClient {
  EmbyJellyfinClient._();

  static const String _authHeaderValue =
      'MediaBrowser Client="DeepCloud", Device="Client", DeviceId="deepcloud-client", Version="1.0"';

  static final Map<String, ({String token, String userId})> _sessionCache = {};

  static String _join(String baseUrl, String path) {
    final b = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final p = path.startsWith('/') ? path : '/$path';
    return '$b$p';
  }

  static Map<String, String> _headers([String? token]) => {
        'X-Emby-Authorization': _authHeaderValue,
        'Content-Type': 'application/json',
        if (token != null && token.isNotEmpty) 'X-Emby-Token': token,
      };

  static Future<({String token, String userId})> authenticate(
    ToolkitResourceEntry entry,
    Dio dio, {
    CancelToken? cancelToken,
    bool forceRefresh = false,
  }) async {
    final cacheKey = '${entry.id}|${entry.baseUrl}|${entry.username}';
    if (!forceRefresh && _sessionCache.containsKey(cacheKey)) {
      return _sessionCache[cacheKey]!;
    }
    if (entry.baseUrl.trim().isEmpty) {
      throw StateError('请先配置 ${entry.badgeLabel} 服务器地址');
    }
    final resp = await dio.post<dynamic>(
      _join(entry.baseUrl, '/Users/AuthenticateByName'),
      data: {'Username': entry.username, 'Pw': entry.secret},
      cancelToken: cancelToken,
      options: Options(
        headers: _headers(),
        sendTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 10),
        validateStatus: (_) => true,
      ),
    );
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      throw StateError('服务器认证失败 (HTTP ${resp.statusCode})，请检查账号或密码');
    }
    if ((resp.statusCode ?? 0) < 200 || (resp.statusCode ?? 0) >= 300) {
      throw StateError('服务器返回 HTTP ${resp.statusCode}，请确认地址与服务类型');
    }
    final data = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
    if (data is! Map) {
      throw StateError('认证响应格式异常');
    }
    final token = data['AccessToken']?.toString() ?? '';
    final userObj = data['User'] is Map ? data['User'] as Map : const {};
    final userId = userObj['Id']?.toString() ?? entry.remoteUserId;
    if (token.isEmpty || userId.isEmpty) {
      throw StateError('认证响应缺少 AccessToken 或 User.Id');
    }
    final session = (token: token, userId: userId);
    _sessionCache[cacheKey] = session;
    return session;
  }

  static Future<List<Map<String, dynamic>>> fetchCategories(
    ToolkitResourceEntry entry,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    final session = await authenticate(entry, dio, cancelToken: cancelToken);
    final resp = await dio.get<dynamic>(
      _join(entry.baseUrl, '/Users/${session.userId}/Views'),
      cancelToken: cancelToken,
      options: Options(headers: _headers(session.token), validateStatus: (_) => true),
    );
    final items = _extractItemsList(resp.data);
    final cats = <Map<String, dynamic>>[
      const {'label': '全部媒体库', 'value': ''},
    ];
    for (final it in items) {
      final id = '${it['Id'] ?? ''}'.trim();
      final name = '${it['Name'] ?? ''}'.trim();
      if (id.isNotEmpty && name.isNotEmpty) {
        cats.add({'label': name, 'value': id});
      }
    }
    return cats;
  }

  static Future<List<Map<String, dynamic>>> fetchItems(
    ToolkitResourceEntry entry,
    Dio dio, {
    String parentId = '',
    int page = 1,
    int limit = 24,
    CancelToken? cancelToken,
  }) async {
    final session = await authenticate(entry, dio, cancelToken: cancelToken);
    final startIdx = ((page - 1).clamp(0, 999)) * limit;
    final query = <String, dynamic>{
      if (parentId.trim().isNotEmpty) 'ParentId': parentId.trim(),
      if (parentId.trim().isEmpty) 'Recursive': 'true',
      if (parentId.trim().isEmpty) 'IncludeItemTypes': 'Movie,Series',
      'Fields': 'Overview,PrimaryImageAspectRatio,ProductionYear,CommunityRating',
      'SortBy': 'DateCreated,SortName',
      'SortOrder': 'Descending',
      'StartIndex': startIdx,
      'Limit': limit,
    };
    final resp = await dio.get<dynamic>(
      _join(entry.baseUrl, '/Users/${session.userId}/Items'),
      queryParameters: query,
      cancelToken: cancelToken,
      options: Options(headers: _headers(session.token), validateStatus: (_) => true),
    );
    return _normalizeItems(entry, _extractItemsList(resp.data), session.token);
  }

  static Future<List<Map<String, dynamic>>> search(
    ToolkitResourceEntry entry,
    Dio dio, {
    required String keyword,
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    if (keyword.trim().isEmpty) return const [];
    final session = await authenticate(entry, dio, cancelToken: cancelToken);
    final resp = await dio.get<dynamic>(
      _join(entry.baseUrl, '/Users/${session.userId}/Items'),
      queryParameters: {
        'SearchTerm': keyword.trim(),
        'Recursive': 'true',
        'IncludeItemTypes': 'Movie,Series,Episode,Video',
        'Fields': 'Overview,ProductionYear,CommunityRating',
        'StartIndex': ((page - 1).clamp(0, 999)) * 20,
        'Limit': 20,
      },
      cancelToken: cancelToken,
      options: Options(headers: _headers(session.token), validateStatus: (_) => true),
    );
    return _normalizeItems(entry, _extractItemsList(resp.data), session.token);
  }

  static Future<Map<String, dynamic>> fetchDetail(
    ToolkitResourceEntry entry,
    Dio dio, {
    required String itemId,
    String title = '',
    String cover = '',
    CancelToken? cancelToken,
  }) async {
    final session = await authenticate(entry, dio, cancelToken: cancelToken);
    final itemResp = await dio.get<dynamic>(
      _join(entry.baseUrl, '/Users/${session.userId}/Items/$itemId'),
      cancelToken: cancelToken,
      options: Options(headers: _headers(session.token), validateStatus: (_) => true),
    );
    final itemMap = itemResp.data is String
        ? (jsonDecode(itemResp.data as String) as Map<String, dynamic>)
        : (itemResp.data is Map ? Map<String, dynamic>.from(itemResp.data as Map) : <String, dynamic>{});

    final itemType = '${itemMap['Type'] ?? ''}';
    final playlists = <Map<String, dynamic>>[];

    if (itemType == 'Series') {
      final epsResp = await dio.get<dynamic>(
        _join(entry.baseUrl, '/Shows/$itemId/Episodes'),
        queryParameters: {'UserId': session.userId, 'Fields': 'Overview'},
        cancelToken: cancelToken,
        options: Options(headers: _headers(session.token), validateStatus: (_) => true),
      );
      final eps = _extractItemsList(epsResp.data);
      final mappedEps = <Map<String, dynamic>>[];
      for (final ep in eps) {
        final epId = '${ep['Id'] ?? ''}';
        if (epId.isEmpty) continue;
        final epNum = ep['IndexNumber'] != null ? '第${ep['IndexNumber']}集 ' : '';
        mappedEps.add({
          'name': '$epNum${ep['Name'] ?? epId}'.trim(),
          'url': buildDirectPlayUrl(entry.baseUrl, epId, session.token),
        });
      }
      if (mappedEps.isNotEmpty) {
        playlists.add({'name': '${entry.badgeLabel} 直连', 'episodes': mappedEps});
      }
    } else if (itemId.isNotEmpty) {
      playlists.add({
        'name': '${entry.badgeLabel} 直连',
        'episodes': [
          {
            'name': '原画直连播放',
            'url': buildDirectPlayUrl(entry.baseUrl, itemId, session.token),
          }
        ],
      });
    }

    return {
      'id': itemId,
      'title': '${itemMap['Name'] ?? title}',
      'cover': cover.isNotEmpty ? cover : buildPosterUrl(entry.baseUrl, itemId, itemMap, session.token),
      'description': '${itemMap['Overview'] ?? ''}'.trim(),
      'year': '${itemMap['ProductionYear'] ?? ''}',
      'rating': itemMap['CommunityRating'] ?? 0,
      'playlists': playlists,
    };
  }

  static String buildDirectPlayUrl(String baseUrl, String itemId, String token) {
    final encodedToken = Uri.encodeQueryComponent(token);
    return _join(baseUrl, '/Videos/$itemId/stream?static=true&api_key=$encodedToken');
  }

  static String buildPosterUrl(String baseUrl, String itemId, Map item, String token) {
    final imgTags = item['ImageTags'] is Map ? item['ImageTags'] as Map : const {};
    final tag = imgTags['Primary']?.toString() ?? '';
    if (itemId.isEmpty || tag.isEmpty) return '';
    return _join(baseUrl, '/Items/$itemId/Images/Primary?tag=$tag&maxWidth=480&api_key=${Uri.encodeQueryComponent(token)}');
  }

  static List<Map<String, dynamic>> _extractItemsList(dynamic raw) {
    final data = raw is String ? jsonDecode(raw) : raw;
    if (data is Map && data['Items'] is List) {
      return (data['Items'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return const [];
  }

  static List<Map<String, dynamic>> _normalizeItems(
    ToolkitResourceEntry entry,
    List<Map<String, dynamic>> items,
    String token,
  ) {
    return items.map((it) {
      final id = '${it['Id'] ?? ''}'.trim();
      final cover = buildPosterUrl(entry.baseUrl, id, it, token);
      final year = '${it['ProductionYear'] ?? ''}'.trim();
      final rating = it['CommunityRating'];
      final badge = rating != null && '$rating' != '0'
          ? '★ $rating'
          : (year.isNotEmpty ? year : entry.badgeLabel);
      return <String, dynamic>{
        'id': id,
        'title': '${it['Name'] ?? ''}'.trim(),
        'cover': cover,
        'banner': cover,
        'badge': badge,
        'subtitle': '${it['Overview'] ?? ''}'.trim(),
        'description': '${it['Overview'] ?? ''}'.trim(),
        'year': year,
        'url': id,
        'sourceId': entry.id,
        'sourceType': entry.kind,
      };
    }).where((m) => (m['id'] as String).isNotEmpty && (m['title'] as String).isNotEmpty).toList();
  }

  static Future<List<Map<String, dynamic>>> upsertFromToolkitStep(Map<String, dynamic> step) async {
    final baseUrl = '${step['baseUrl'] ?? ''}'.trim();
    if (baseUrl.isNotEmpty) {
      final id = '${step['id'] ?? 'ms_${baseUrl.hashCode.abs()}'}'.trim();
      final kind = '${step['kind'] ?? 'emby'}'.trim().toLowerCase();
      final title = '${step['title'] ?? '媒体服务器'}'.trim();
      final secret = '${step['secret'] ?? step['token'] ?? ''}'.trim();
      await DslResourceSourceStore.upsert(ToolkitResourceEntry(
        id: id,
        kind: const {'emby', 'jellyfin', 'fnos'}.contains(kind) ? kind : 'emby',
        title: title.isEmpty ? '媒体服务器' : title,
        baseUrl: baseUrl,
        secret: secret,
      ));
      if (secret.isNotEmpty) {
        await LocalCredentialVaultService.saveSecret('media_server', id, secret, accountName: title);
      }
    }
    final updated = await DslResourceSourceStore.loadAll(kindFilter: 'emby,jellyfin,fnos');
    return updated.map((e) => e.toSourceCardMap()).toList();
  }

  static void resetSessionCacheForTest() => _sessionCache.clear();
}
