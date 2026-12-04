import 'dart:convert';
import 'package:dio/dio.dart';
import 'netdisk_account_store.dart';

/// TVBox 线路网盘分享链接（夸克 / UC / 百度）本机凭据直链解析器
class NetdiskShareResolver {
  NetdiskShareResolver._();

  static const String _browserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0.0.0 Safari/537.36';

  static String? detectProvider(String rawUrl) {
    final lower = rawUrl.trim().toLowerCase();
    if (lower.isEmpty) return null;
    for (final meta in kNetdiskProviderCatalog.values) {
      if (meta.matchesShareUrl(lower)) return meta.provider;
    }
    return null;
  }

  static ({String shareId, String passcode}) extractShareParams(String rawUrl, {String passcode = ''}) {
    final uri = Uri.tryParse(rawUrl.trim());
    final pwdFromQuery = uri?.queryParameters['pwd'] ?? uri?.queryParameters['passcode'] ?? '';
    final effectivePwd = passcode.trim().isNotEmpty ? passcode.trim() : pwdFromQuery.trim();
    final match = RegExp(r'/(?:s|t)/([A-Za-z0-9_-]+)').firstMatch(rawUrl);
    return (shareId: match?.group(1) ?? '', passcode: effectivePwd);
  }

  static Future<Map<String, dynamic>> resolveSharePlay(
    String rawUrl,
    Dio dio, {
    String passcode = '',
    CancelToken? cancelToken,
  }) async {
    final provider = detectProvider(rawUrl);
    if (provider == null) {
      return {'url': rawUrl.trim()};
    }
    final meta = NetdiskAccountStore.metaOf(provider);
    final cookie = await NetdiskAccountStore.getCredential(provider);
    if (cookie.isEmpty) {
      return {
        'url': '',
        'needLogin': true,
        'provider': provider,
        'error': '该线路来自${meta.title}分享，请先在「网盘账号」中登录${meta.title}后再播放',
      };
    }

    final parsed = extractShareParams(rawUrl, passcode: passcode);
    if (provider == 'quark' || provider == 'uc') {
      return _resolveQuarkLikeShare(
        provider: provider,
        shareId: parsed.shareId,
        passcode: parsed.passcode,
        cookie: cookie,
        dio: dio,
        cancelToken: cancelToken,
      );
    }
    if (provider == 'alipan') {
      return _resolveAlipanShare(
        shareId: parsed.shareId,
        passcode: parsed.passcode,
        refreshToken: cookie,
        meta: meta,
        dio: dio,
        cancelToken: cancelToken,
      );
    }
    return _resolveCredentialAttachedShare(rawUrl: rawUrl, credential: cookie, meta: meta);
  }

  static Future<Map<String, dynamic>> _resolveQuarkLikeShare({
    required String provider,
    required String shareId,
    required String passcode,
    required String cookie,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    if (shareId.isEmpty) {
      return {'url': '', 'error': '无法识别网盘分享 ID'};
    }
    final meta = NetdiskAccountStore.metaOf(provider);
    final apiBase = provider == 'uc' ? 'https://pc-api.uc.cn' : 'https://drive-pc.quark.cn';
    final pr = provider == 'uc' ? 'UCBrowser' : 'ucpro';
    final headers = {
      'Cookie': cookie,
      'User-Agent': _browserUa,
      'Referer': meta.referer,
      'Content-Type': 'application/json',
    };

    try {
      final tokenResp = await dio.post<dynamic>(
        '$apiBase/1/clouddrive/share/sharepage/token?pr=$pr&fr=pc',
        data: {'pwd_id': shareId, 'passcode': passcode},
        cancelToken: cancelToken,
        options: Options(headers: headers, validateStatus: (_) => true),
      );
      final tokenMap = _decodeMap(tokenResp.data);
      final stoken = (tokenMap['data'] is Map ? tokenMap['data']['stoken'] : null)?.toString() ?? '';
      if (stoken.isEmpty) {
        final msg = tokenMap['message']?.toString() ?? '获取分享令牌失败，请检查登录状态';
        return {'url': '', 'provider': provider, 'error': msg};
      }

      final detailResp = await dio.get<dynamic>(
        '$apiBase/1/clouddrive/share/sharepage/detail',
        queryParameters: {'pr': pr, 'fr': 'pc', 'pwd_id': shareId, 'stoken': stoken, 'pdir_fid': '0', '_page': 1, '_size': 50},
        cancelToken: cancelToken,
        options: Options(headers: headers, validateStatus: (_) => true),
      );
      final detailMap = _decodeMap(detailResp.data);
      final files = (detailMap['data'] is Map && detailMap['data']['list'] is List)
          ? (detailMap['data']['list'] as List).whereType<Map>().toList()
          : const <Map>[];
      final videoFile = files.firstWhere(
        (f) => f['dir'] != true,
        orElse: () => const {},
      );
      final fid = '${videoFile['fid'] ?? ''}'.trim();
      final shareFidToken = '${videoFile['share_fid_token'] ?? ''}'.trim();
      if (fid.isEmpty) {
        return {'url': '', 'provider': provider, 'error': '网盘分享目录中未找到可播放文件'};
      }

      final dlResp = await dio.post<dynamic>(
        '$apiBase/1/clouddrive/file/download?pr=$pr&fr=pc',
        data: {
          'fids': [fid],
          if (shareFidToken.isNotEmpty) 'fids_token': [shareFidToken],
        },
        cancelToken: cancelToken,
        options: Options(headers: headers, validateStatus: (_) => true),
      );
      final dlMap = _decodeMap(dlResp.data);
      final list = dlMap['data'] is List ? dlMap['data'] as List : const [];
      final rawUrl = (list.isNotEmpty && list.first is Map) ? '${list.first['download_url'] ?? ''}'.trim() : '';
      if (rawUrl.isEmpty) {
        return {'url': '', 'provider': provider, 'error': dlMap['message']?.toString() ?? '未获取到网盘直链，请重新登录重试'};
      }
      return {
        'url': '$rawUrl@Cookie=$cookie@Referer=${meta.referer}',
        'provider': provider,
        'headers': {'Cookie': cookie, 'Referer': meta.referer},
      };
    } catch (e) {
      return {'url': '', 'provider': provider, 'error': '${meta.title}直链解析异常: $e'};
    }
  }

  static Future<Map<String, dynamic>> _resolveAlipanShare({
    required String shareId,
    required String passcode,
    required String refreshToken,
    required NetdiskProviderMeta meta,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    if (shareId.isEmpty) {
      return {'url': '', 'error': '无法识别阿里云盘分享 ID'};
    }
    final headers = {
      'User-Agent': _browserUa,
      'Referer': meta.referer,
      'Content-Type': 'application/json',
    };
    try {
      final tokenResp = await dio.post<dynamic>(
        'https://auth.aliyundrive.com/v2/account/token',
        data: {'grant_type': 'refresh_token', 'refresh_token': refreshToken.trim()},
        cancelToken: cancelToken,
        options: Options(headers: headers, validateStatus: (_) => true),
      );
      final tokenMap = _decodeMap(tokenResp.data);
      final accessToken = '${tokenMap['access_token'] ?? ''}'.trim();
      if (accessToken.isEmpty) {
        return {'url': '', 'provider': 'alipan', 'needLogin': true, 'error': '阿里云盘 refresh_token 已失效，请重新扫码登录'};
      }

      final shareTokenResp = await dio.post<dynamic>(
        'https://api.aliyundrive.com/v2/share_link/get_share_token',
        data: {'share_id': shareId, 'share_pwd': passcode},
        cancelToken: cancelToken,
        options: Options(headers: headers, validateStatus: (_) => true),
      );
      final stMap = _decodeMap(shareTokenResp.data);
      final shareToken = '${stMap['share_token'] ?? ''}'.trim();
      if (shareToken.isEmpty) {
        return {'url': '', 'provider': 'alipan', 'error': '${stMap['message'] ?? '获取阿里云盘分享令牌失败'}'};
      }

      final listResp = await dio.post<dynamic>(
        'https://api.aliyundrive.com/adrive/v2/file/list_by_share',
        data: {'share_id': shareId, 'parent_file_id': 'root', 'limit': 50, 'order_by': 'name', 'order_direction': 'ASC'},
        cancelToken: cancelToken,
        options: Options(headers: {...headers, 'x-share-token': shareToken}, validateStatus: (_) => true),
      );
      final listMap = _decodeMap(listResp.data);
      final items = listMap['items'] is List ? (listMap['items'] as List).whereType<Map>().toList() : const <Map>[];
      final picked = items.firstWhere(
        (f) => f['type'] == 'file' && f['category'] == 'video',
        orElse: () => items.firstWhere((f) => f['type'] == 'file', orElse: () => const {}),
      );
      final fileId = '${picked['file_id'] ?? ''}'.trim();
      if (fileId.isEmpty) {
        return {'url': '', 'provider': 'alipan', 'error': '阿里云盘分享目录中未找到可播放文件'};
      }

      final authHdrs = {...headers, 'Authorization': 'Bearer $accessToken', 'x-share-token': shareToken};
      final dlResp = await dio.post<dynamic>(
        'https://api.aliyundrive.com/v2/file/get_share_link_download_url',
        data: {'share_id': shareId, 'file_id': fileId, 'expire_sec': 600},
        cancelToken: cancelToken,
        options: Options(headers: authHdrs, validateStatus: (_) => true),
      );
      final dlMap = _decodeMap(dlResp.data);
      var rawUrl = '${dlMap['download_url'] ?? dlMap['url'] ?? ''}'.trim();
      if (rawUrl.isEmpty) {
        final previewResp = await dio.post<dynamic>(
          'https://api.aliyundrive.com/v2/file/get_share_link_video_preview_play_info',
          data: {'share_id': shareId, 'file_id': fileId, 'category': 'live_transcoding'},
          cancelToken: cancelToken,
          options: Options(headers: authHdrs, validateStatus: (_) => true),
        );
        final pvMap = _decodeMap(previewResp.data);
        final pvInfo = pvMap['video_preview_play_info'] is Map ? pvMap['video_preview_play_info'] as Map : const {};
        final list = pvInfo['live_transcoding_task_list'] is List ? (pvInfo['live_transcoding_task_list'] as List).whereType<Map>().toList() : const <Map>[];
        for (final t in list.reversed) {
          final u = '${t['url'] ?? ''}'.trim();
          if (u.isNotEmpty) {
            rawUrl = u;
            break;
          }
        }
      }
      if (rawUrl.isEmpty) {
        return {'url': '', 'provider': 'alipan', 'error': '${dlMap['message'] ?? '未获取到阿里云盘直链'}'};
      }
      return {
        'url': '$rawUrl@Referer=${meta.referer}',
        'title': '${picked['name'] ?? ''}'.trim(),
        'provider': 'alipan',
        'headers': {'Referer': meta.referer},
      };
    } catch (e) {
      return {'url': '', 'provider': 'alipan', 'error': '阿里云盘直链解析异常: $e'};
    }
  }

  static Map<String, dynamic> _resolveCredentialAttachedShare({
    required String rawUrl,
    required String credential,
    required NetdiskProviderMeta meta,
  }) {
    final clean = rawUrl.trim();
    final cred = credential.trim();
    if (meta.bearerTokenHeader && !cred.contains('=')) {
      return {
        'url': '$clean@Authorization=Bearer $cred@Referer=${meta.referer}',
        'provider': meta.provider,
        'headers': {'Authorization': 'Bearer $cred', 'Referer': meta.referer},
      };
    }
    return {
      'url': '$clean@Cookie=$cred@Referer=${meta.referer}',
      'provider': meta.provider,
      'headers': {'Cookie': cred, 'Referer': meta.referer},
    };
  }

  static Map<String, dynamic> _decodeMap(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return const {};
  }
}
