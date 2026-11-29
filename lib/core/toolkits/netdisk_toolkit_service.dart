import 'dart:convert';
import 'package:dio/dio.dart';
import 'netdisk_account_store.dart';
import 'toolkit_models.dart';

/// 通用纯白盒网盘与 WebDAV / AList / 阿里云盘 / 夸克直链解析工具包
///
/// 零预置账户、零固定站点域名；所有令牌/Cookie/WebDAV 密码来自用户显式配置或本机扫码登录态，
/// 解析产生的鉴权头随播放链接一并输出，供播放器安全注入。
class NetdiskToolkitService {
  NetdiskToolkitService._();

  static const String _alipanOpenApi = 'https://openapi.alipan.com';
  static const String _alipanReferer = 'https://www.aliyundrive.com/';
  static const String _quarkBase = 'https://drive-pc.quark.cn';
  static const String _quarkReferer = 'https://pan.quark.cn/';
  static const String _browserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0.0.0 Safari/537.36';

  static Future<String> _resolveSecret(ToolkitResourceEntry entry) async {
    final direct = entry.secret.trim();
    if (direct.isNotEmpty) return direct;
    if (entry.kind == 'quark' || entry.kind == 'alipan') {
      return NetdiskAccountStore.getCredential(entry.kind);
    }
    return '';
  }

  static String _join(String baseUrl, String path) {
    final b = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final p = path.startsWith('/') ? path : '/$path';
    return '$b$p';
  }

  /// 列举网盘目录条目并统一转为四段式卡片记录
  static Future<List<Map<String, dynamic>>> browse(
    ToolkitResourceEntry entry,
    Dio dio, {
    String dirId = '',
    CancelToken? cancelToken,
  }) async {
    switch (entry.kind) {
      case 'webdav':
        return _browseWebdav(entry, dio, dirId: dirId, cancelToken: cancelToken);
      case 'alist':
        return _browseAlist(entry, dio, dirId: dirId, cancelToken: cancelToken);
      case 'alipan':
        return _browseAlipan(entry, dio, dirId: dirId, cancelToken: cancelToken);
      case 'quark':
        return _browseQuark(entry, dio, dirId: dirId, cancelToken: cancelToken);
      default:
        return const [];
    }
  }

  /// 获取文件详情与带防盗链头的直链播放列表
  static Future<Map<String, dynamic>> resolvePlayDetail(
    ToolkitResourceEntry entry,
    Dio dio, {
    required String itemId,
    String title = '',
    CancelToken? cancelToken,
  }) async {
    if (entry.kind == 'webdav') {
      final url = _buildWebdavAuthUrl(entry, itemId);
      return {
        'id': itemId,
        'title': title.isNotEmpty ? title : itemId.split('/').last,
        'playlists': [
          {
            'name': 'WebDAV 直连',
            'episodes': [
              {'name': '直接播放', 'url': url},
            ],
          }
        ],
      };
    }
    if (entry.kind == 'alist') {
      final resp = await dio.post<dynamic>(
        _join(entry.baseUrl, '/api/fs/get'),
        data: {'path': itemId.startsWith('/') ? itemId : '/$itemId', 'password': ''},
        cancelToken: cancelToken,
        options: Options(
          headers: {if (entry.secret.isNotEmpty) 'Authorization': entry.secret},
          validateStatus: (_) => true,
        ),
      );
      final data = _decodeJsonMap(resp.data);
      final rawUrl = (data['data'] is Map ? data['data']['raw_url'] : null)?.toString() ?? '';
      return {
        'id': itemId,
        'title': title,
        'playlists': rawUrl.isNotEmpty
            ? [
                {
                  'name': 'AList 直连',
                  'episodes': [
                    {'name': '原画播放', 'url': rawUrl}
                  ],
                }
              ]
            : const [],
      };
    }
    if (entry.kind == 'alipan') {
      final secret = await _resolveSecret(entry);
      final tok = await _refreshAlipanToken(secret, dio, cancelToken: cancelToken);
      final driveId = tok.driveId.isNotEmpty ? tok.driveId : entry.remoteUserId;
      final resp = await dio.post<dynamic>(
        '$_alipanOpenApi/adrive/v1.0/openFile/getDownloadUrl',
        data: {'drive_id': driveId, 'file_id': itemId},
        cancelToken: cancelToken,
        options: Options(headers: {'Authorization': 'Bearer ${tok.accessToken}'}, validateStatus: (_) => true),
      );
      final map = _decodeJsonMap(resp.data);
      final url = map['url']?.toString() ?? '';
      final taggedUrl = url.isNotEmpty ? '$url@Referer=$_alipanReferer' : '';
      return {
        'id': itemId,
        'title': title,
        'playlists': taggedUrl.isNotEmpty
            ? [
                {
                  'name': '阿里云盘直链',
                  'episodes': [
                    {'name': '原画直链', 'url': taggedUrl}
                  ],
                }
              ]
            : const [],
      };
    }
    if (entry.kind == 'quark') {
      final secret = await _resolveSecret(entry);
      final resp = await dio.post<dynamic>(
        '$_quarkBase/1/clouddrive/file/download?pr=ucpro&fr=pc',
        data: {'fids': [itemId]},
        cancelToken: cancelToken,
        options: Options(
          headers: {'Cookie': secret, 'User-Agent': _browserUa, 'Referer': _quarkReferer},
          validateStatus: (_) => true,
        ),
      );
      final map = _decodeJsonMap(resp.data);
      final list = map['data'] is List ? map['data'] as List : const [];
      final rawUrl = (list.isNotEmpty && list.first is Map) ? '${list.first['download_url'] ?? ''}' : '';
      final taggedUrl = rawUrl.isNotEmpty ? '$rawUrl@Cookie=$secret@Referer=$_quarkReferer' : '';
      return {
        'id': itemId,
        'title': title,
        'playlists': taggedUrl.isNotEmpty
            ? [
                {
                  'name': '夸克网盘直链',
                  'episodes': [
                    {'name': '原画直链', 'url': taggedUrl}
                  ],
                }
              ]
            : const [],
      };
    }
    return {'id': itemId, 'title': title, 'playlists': const []};
  }

  static Future<List<Map<String, dynamic>>> _browseWebdav(
    ToolkitResourceEntry entry,
    Dio dio, {
    required String dirId,
    CancelToken? cancelToken,
  }) async {
    final cleanDir = dirId.replaceAll(RegExp(r'^/+|/+$'), '');
    final target = _join(entry.baseUrl, cleanDir.isEmpty ? '/' : '/${Uri.encodeFull(cleanDir)}/');
    final headers = <String, dynamic>{
      'Depth': '1',
      'Content-Type': 'application/xml',
    };
    if (entry.username.isNotEmpty || entry.secret.isNotEmpty) {
      final token = base64Encode(utf8.encode('${entry.username}:${entry.secret}'));
      headers['Authorization'] = 'Basic $token';
    }
    final resp = await dio.request<String>(
      target,
      cancelToken: cancelToken,
      options: Options(method: 'PROPFIND', headers: headers, validateStatus: (_) => true),
    );
    if (resp.statusCode != 207 && resp.statusCode != 200) {
      throw StateError('WebDAV PROPFIND 返回 HTTP ${resp.statusCode}');
    }
    return parseWebdavMultistatusXml(entry, resp.data ?? '', selfDir: cleanDir);
  }

  /// 纯函数：解析 WebDAV PROPFIND XML 响应（零外部依赖，兼容任意 DAV 命名空间前缀）
  static List<Map<String, dynamic>> parseWebdavMultistatusXml(
    ToolkitResourceEntry entry,
    String xmlText, {
    String selfDir = '',
  }) {
    final basePath = Uri.tryParse(entry.baseUrl)?.path.replaceAll(RegExp(r'/+$'), '') ?? '';
    final out = <Map<String, dynamic>>[];
    final respRegex = RegExp(
      r'<(?:[A-Za-z0-9_-]+:)?response\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9_-]+:)?response>',
      caseSensitive: false,
    );
    final hrefRegex = RegExp(
      r'<(?:[A-Za-z0-9_-]+:)?href\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9_-]+:)?href>',
      caseSensitive: false,
    );
    final displayRegex = RegExp(
      r'<(?:[A-Za-z0-9_-]+:)?displayname\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9_-]+:)?displayname>',
      caseSensitive: false,
    );
    final collRegex = RegExp(r'<(?:[A-Za-z0-9_-]+:)?collection\b', caseSensitive: false);

    for (final m in respRegex.allMatches(xmlText)) {
      final block = m.group(1) ?? '';
      final href = (hrefRegex.firstMatch(block)?.group(1) ?? '').trim();
      if (href.isEmpty) continue;
      final decodedPath = Uri.decodeFull(Uri.tryParse(href)?.path ?? href);
      final relative = (decodedPath.startsWith(basePath) ? decodedPath.substring(basePath.length) : decodedPath)
          .replaceAll(RegExp(r'^/+|/+$'), '');
      if (relative == selfDir.replaceAll(RegExp(r'^/+|/+$'), '')) continue;
      final isDir = collRegex.hasMatch(block);
      final display = (displayRegex.firstMatch(block)?.group(1) ?? '').trim();
      final name = display.isNotEmpty ? display : (relative.split('/').lastOrNull ?? relative);
      if (name.isEmpty) continue;
      out.add({
        'id': relative,
        'title': name,
        'cover': '',
        'badge': isDir ? '目录' : 'WebDAV',
        'subtitle': relative,
        'url': relative,
        'isDir': isDir,
        'sourceId': entry.id,
        'sourceType': entry.kind,
      });
    }
    return out;
  }

  static String _buildWebdavAuthUrl(ToolkitResourceEntry entry, String relPath) {
    final cleanRel = relPath.replaceAll(RegExp(r'^/+'), '');
    final full = _join(entry.baseUrl, '/${Uri.encodeFull(cleanRel)}');
    if (entry.username.isEmpty) return full;
    final parsed = Uri.tryParse(full);
    if (parsed == null) return full;
    return parsed.replace(userInfo: '${Uri.encodeComponent(entry.username)}:${Uri.encodeComponent(entry.secret)}').toString();
  }

  static Future<List<Map<String, dynamic>>> _browseAlist(
    ToolkitResourceEntry entry,
    Dio dio, {
    required String dirId,
    CancelToken? cancelToken,
  }) async {
    final reqPath = dirId.trim().isEmpty ? '/' : (dirId.startsWith('/') ? dirId : '/$dirId');
    final resp = await dio.post<dynamic>(
      _join(entry.baseUrl, '/api/fs/list'),
      data: {'path': reqPath, 'password': '', 'page': 1, 'per_page': 60, 'refresh': false},
      cancelToken: cancelToken,
      options: Options(
        headers: {if (entry.secret.isNotEmpty) 'Authorization': entry.secret},
        validateStatus: (_) => true,
      ),
    );
    final map = _decodeJsonMap(resp.data);
    final content = (map['data'] is Map && map['data']['content'] is List) ? map['data']['content'] as List : const [];
    return content.whereType<Map>().map((item) {
      final name = '${item['name'] ?? ''}'.trim();
      final isDir = item['is_dir'] == true;
      final fullPath = reqPath == '/' ? '/$name' : '$reqPath/$name';
      return {
        'id': fullPath,
        'title': name,
        'cover': '${item['thumb'] ?? ''}',
        'badge': isDir ? '目录' : 'AList',
        'subtitle': fullPath,
        'url': fullPath,
        'isDir': isDir,
        'sourceId': entry.id,
        'sourceType': entry.kind,
      };
    }).where((m) => (m['title'] as String).isNotEmpty).toList();
  }

  static Future<({String accessToken, String driveId})> _refreshAlipanToken(
    String refreshToken,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    final resp = await dio.post<dynamic>(
      '$_alipanOpenApi/oauth/access_token',
      data: {'grant_type': 'refresh_token', 'refresh_token': refreshToken},
      cancelToken: cancelToken,
      options: Options(validateStatus: (_) => true),
    );
    final map = _decodeJsonMap(resp.data);
    final accessToken = map['access_token']?.toString() ?? '';
    if (accessToken.isEmpty) throw StateError('阿里云盘令牌刷新失败，请检查 refresh_token');
    final driveResp = await dio.post<dynamic>(
      '$_alipanOpenApi/adrive/v1.0/user/getDriveInfo',
      cancelToken: cancelToken,
      options: Options(headers: {'Authorization': 'Bearer $accessToken'}, validateStatus: (_) => true),
    );
    final dMap = _decodeJsonMap(driveResp.data);
    final driveId = (dMap['resource_drive_id'] ?? dMap['default_drive_id'] ?? '').toString();
    return (accessToken: accessToken, driveId: driveId);
  }

  static Future<List<Map<String, dynamic>>> _browseAlipan(
    ToolkitResourceEntry entry,
    Dio dio, {
    required String dirId,
    CancelToken? cancelToken,
  }) async {
    final secret = await _resolveSecret(entry);
    if (secret.isEmpty) throw StateError('请先在「网盘账号」扫码登录或填写阿里云盘 refresh_token');
    final tok = await _refreshAlipanToken(secret, dio, cancelToken: cancelToken);
    final driveId = tok.driveId.isNotEmpty ? tok.driveId : entry.remoteUserId;
    final resp = await dio.post<dynamic>(
      '$_alipanOpenApi/adrive/v1.0/openFile/list',
      data: {'drive_id': driveId, 'parent_file_id': dirId.isEmpty ? 'root' : dirId, 'limit': 50},
      cancelToken: cancelToken,
      options: Options(headers: {'Authorization': 'Bearer ${tok.accessToken}'}, validateStatus: (_) => true),
    );
    final map = _decodeJsonMap(resp.data);
    final items = map['items'] is List ? map['items'] as List : const [];
    return items.whereType<Map>().map((it) {
      final fid = '${it['file_id'] ?? ''}';
      final isDir = it['type'] == 'folder';
      return {
        'id': fid,
        'title': '${it['name'] ?? ''}',
        'cover': '${it['thumbnail'] ?? ''}',
        'badge': isDir ? '目录' : '阿里云盘',
        'url': fid,
        'isDir': isDir,
        'sourceId': entry.id,
        'sourceType': entry.kind,
      };
    }).where((m) => (m['id'] as String).isNotEmpty).toList();
  }

  static Future<List<Map<String, dynamic>>> _browseQuark(
    ToolkitResourceEntry entry,
    Dio dio, {
    required String dirId,
    CancelToken? cancelToken,
  }) async {
    final secret = await _resolveSecret(entry);
    if (secret.isEmpty) throw StateError('请先在「网盘账号」扫码登录夸克网盘或填写 Cookie');
    final pdir = dirId.isEmpty ? '0' : dirId;
    final resp = await dio.get<dynamic>(
      '$_quarkBase/1/clouddrive/file/sort',
      queryParameters: {'pr': 'ucpro', 'fr': 'pc', 'pdir_fid': pdir, '_page': 1, '_size': 50},
      cancelToken: cancelToken,
      options: Options(
        headers: {'Cookie': secret, 'User-Agent': _browserUa, 'Referer': _quarkReferer},
        validateStatus: (_) => true,
      ),
    );
    final map = _decodeJsonMap(resp.data);
    final list = (map['data'] is Map && map['data']['list'] is List) ? map['data']['list'] as List : const [];
    return list.whereType<Map>().map((it) {
      final fid = '${it['fid'] ?? ''}';
      final isDir = it['dir'] == true;
      return {
        'id': fid,
        'title': '${it['file_name'] ?? ''}',
        'cover': '${it['big_thumbnail'] ?? it['thumbnail'] ?? ''}',
        'badge': isDir ? '目录' : '夸克',
        'url': fid,
        'isDir': isDir,
        'sourceId': entry.id,
        'sourceType': entry.kind,
      };
    }).where((m) => (m['id'] as String).isNotEmpty).toList();
  }

  static Map<String, dynamic> _decodeJsonMap(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final d = jsonDecode(raw);
        if (d is Map) return Map<String, dynamic>.from(d);
      } catch (_) {}
    }
    return const {};
  }
}
