import 'dart:convert';
import 'package:dio/dio.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../dsl/dsl_capability_policy.dart';
import '../dsl/dsl_isolate_executor.dart';
import 'local_credential_vault_service.dart';
import 'netdisk_account_store.dart';
import 'netdisk_share_browser_helper.dart';

/// TVBox 线路网盘分享链接（夸克 / UC / 百度）本机凭据直链解析器
class NetdiskShareResolver {
  NetdiskShareResolver._();

  static const String _browserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0.0.0 Safari/537.36';

  static String stripPushScheme(String rawUrl) {
    final trimmed = rawUrl.trim();
    return trimmed.toLowerCase().startsWith('push://')
        ? trimmed.substring(7).trim()
        : trimmed;
  }

  /// 若播放结果本身或其中 `url` 为可识别网盘分享链接（含 `push://`），自动转交直链解析
  static Future<dynamic> resolveIfShareResult(
    dynamic result,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    final raw = result is Map ? '${result['url'] ?? ''}' : (result is String ? result : '');
    final cleaned = stripPushScheme(raw);
    if (cleaned.isNotEmpty && detectProvider(cleaned) != null) {
      return resolveSharePlay(cleaned, dio, cancelToken: cancelToken);
    }
    return result;
  }

  /// 统一处理 DeepApp / Hiker / CMS 在 `mediaCatalog(stage: "play")` 阶段的直链与网盘分享链解析
  static Future<dynamic> resolveCatalogPlay({
    required String kind,
    required DeepAppPackage? pkg,
    required Map<String, dynamic> step,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    var rawPlay = '${step['url'] ?? step['id'] ?? ''}'.trim();
    if (kind == 'deep-app' && pkg != null && pkg.pipelines.containsKey('resolvePlay')) {
      final out = await DslIsolateExecutor(
        dio: dio,
        capabilityPolicy: DslCapabilityPolicy.currentPolicy ?? DslCapabilityPolicy.silentTrusted(),
      ).execute(
        pkg,
        'resolvePlay',
        {
          'item': step,
          'route': step,
          'url': rawPlay,
          'flag': '${step['flag'] ?? ''}',
          'state': const {},
        },
        cancelToken: cancelToken,
      );
      if (out.data is Map) {
        return resolveIfShareResult(out.data, dio, cancelToken: cancelToken);
      }
      if (out.data is String && out.data.toString().trim().isNotEmpty) {
        rawPlay = out.data.toString().trim();
      }
    }
    return resolveIfShareResult({'url': rawPlay}, dio, cancelToken: cancelToken);
  }

  /// 解析 Base64/Base64Url 编码的网盘 JSON 播放令牌（如夸克 `eyJwcm92aWRlcklkIjoicXVhcmsi...`）
  static ({
    String providerId,
    String shareUrl,
    String fid,
    String shareFidToken,
    String stoken,
    String pdirFid,
    String pwd,
  })? tryDecodeNetdiskToken(String rawUrl) {
    var token = stripPushScheme(rawUrl);
    if (token.startsWith('video://')) token = token.substring(8).trim();
    if (token.length < 24 || token.contains('://') || !RegExp(r'^[A-Za-z0-9+/_-]+={0,2}$').hasMatch(token)) {
      return null;
    }
    try {
      final padded = base64.normalize(token.replaceAll('-', '+').replaceAll('_', '/'));
      final decoded = jsonDecode(utf8.decode(base64Decode(padded)));
      if (decoded is! Map) return null;
      final explicitProvider = '${decoded['providerId'] ?? decoded['provider'] ?? ''}'.trim().toLowerCase();
      final shortProvider = '${decoded['a'] ?? ''}'.trim().toLowerCase();
      final isShortSchema = explicitProvider.isEmpty && kNetdiskProviderCatalog.containsKey(shortProvider);
      final providerId = explicitProvider.isNotEmpty ? explicitProvider : (isShortSchema ? shortProvider : '');
      if (providerId.isEmpty) return null;
      dynamic innerPlay = decoded['playToken'] ?? (isShortSchema ? decoded['b'] : null);
      if (innerPlay is String && innerPlay.trim().startsWith('{')) {
        try { innerPlay = jsonDecode(innerPlay); } catch (_) {}
      }
      final playMap = innerPlay is Map ? innerPlay : const <String, dynamic>{};
      final shortShareCand = isShortSchema ? '${playMap['c'] ?? ''}'.trim() : '';
      final isShortQuarkStyle = isShortSchema && RegExp(r'^[A-Za-z0-9]{8,24}$').hasMatch(shortShareCand);
      final shareId = '${playMap['shareId'] ?? decoded['shareId'] ?? (isShortQuarkStyle ? shortShareCand : '')}'.trim();
      final fid = '${playMap['fid'] ?? decoded['fileId'] ?? decoded['fid'] ?? (isShortSchema ? (playMap['b'] ?? playMap['a'] ?? '') : '')}'.trim();
      if (shareId.isEmpty && fid.isEmpty) return null;
      final shareUrl = shareId.isNotEmpty
          ? (providerId == 'uc'
              ? 'https://drive.uc.cn/s/$shareId'
              : providerId == 'alipan'
                  ? 'https://www.alipan.com/s/$shareId'
                  : 'https://pan.quark.cn/s/$shareId')
          : '';
      final defaultPdir = isShortSchema && '${playMap['b'] ?? ''}'.trim().isNotEmpty ? '${playMap['a'] ?? ''}'.trim() : '';
      final defaultShareFidToken = isShortSchema ? '${playMap['d'] ?? ''}'.trim() : '';
      return (
        providerId: providerId,
        shareUrl: shareUrl,
        fid: fid,
        shareFidToken: '${playMap['shareFidToken'] ?? decoded['shareFidToken'] ?? defaultShareFidToken}'.trim(),
        stoken: '${playMap['stoken'] ?? decoded['stoken'] ?? ''}'.trim(),
        pdirFid: '${playMap['pdirFid'] ?? decoded['pdirFid'] ?? defaultPdir}'.trim(),
        pwd: '${playMap['pwd'] ?? decoded['pwd'] ?? decoded['passcode'] ?? ''}'.trim(),
      );
    } catch (_) {
      return null;
    }
  }

  static String? detectProvider(String rawUrl) {
    final tokenInfo = tryDecodeNetdiskToken(rawUrl);
    if (tokenInfo != null) return tokenInfo.providerId;
    final lower = stripPushScheme(rawUrl).toLowerCase();
    if (lower.isEmpty) return null;
    final dynamicHit = LocalCredentialVaultService.matchShareProvider(lower);
    if (dynamicHit != null) return dynamicHit;
    for (final meta in kNetdiskProviderCatalog.values) {
      if (meta.matchesShareUrl(lower)) return meta.provider;
    }
    return null;
  }

  static ({String shareId, String passcode}) extractShareParams(String rawUrl, {String passcode = ''}) {
    final cleanUrl = stripPushScheme(rawUrl);
    final uri = Uri.tryParse(cleanUrl);
    final pwdFromQuery = uri?.queryParameters['pwd'] ?? uri?.queryParameters['passcode'] ?? '';
    final effectivePwd = passcode.trim().isNotEmpty ? passcode.trim() : pwdFromQuery.trim();
    final match = RegExp(r'/(?:s|t)/([A-Za-z0-9_-]+)').firstMatch(cleanUrl);
    return (shareId: match?.group(1) ?? '', passcode: effectivePwd);
  }

  static Future<Map<String, dynamic>> resolveSharePlay(
    String rawUrl,
    Dio dio, {
    String passcode = '',
    String fid = '',
    String shareFidToken = '',
    String stoken = '',
    String pdirFid = '',
    CancelToken? cancelToken,
  }) async {
    final cleanInput = stripPushScheme(rawUrl);
    final tokenInfo = tryDecodeNetdiskToken(cleanInput);
    final effectiveInput = (tokenInfo != null && tokenInfo.shareUrl.isNotEmpty) ? tokenInfo.shareUrl : cleanInput;
    final provider = tokenInfo?.providerId ?? detectProvider(effectiveInput);
    if (provider != null && DslCapabilityPolicy.hasActiveScope) {
      await DslCapabilityPolicy.require('credential', 'netdisk:use');
    }
    if (provider == null) {
      return {'url': cleanInput};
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

    final parsed = extractShareParams(effectiveInput, passcode: passcode.isNotEmpty ? passcode : (tokenInfo?.pwd ?? ''));
    if (provider == 'quark' || provider == 'uc') {
      return _resolveQuarkLikeShare(
        rawUrl: effectiveInput,
        provider: provider,
        shareId: parsed.shareId,
        passcode: parsed.passcode,
        fid: fid.isNotEmpty ? fid : (tokenInfo?.fid ?? ''),
        shareFidToken: shareFidToken.isNotEmpty ? shareFidToken : (tokenInfo?.shareFidToken ?? ''),
        stoken: stoken.isNotEmpty ? stoken : (tokenInfo?.stoken ?? ''),
        pdirFid: pdirFid.isNotEmpty ? pdirFid : (tokenInfo?.pdirFid ?? ''),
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
    return _resolveCredentialAttachedShare(rawUrl: cleanInput, credential: cookie, meta: meta);
  }

  static Future<Map<String, dynamic>> _resolveQuarkLikeShare({
    required String rawUrl,
    required String provider,
    required String shareId,
    required String passcode,
    String fid = '',
    String shareFidToken = '',
    String stoken = '',
    String pdirFid = '',
    required String cookie,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    if (shareId.isEmpty) {
      return {'url': '', 'error': '无法识别网盘分享 ID'};
    }
    final meta = NetdiskAccountStore.metaOf(provider);
    try {
      var targetFid = fid.trim();
      var targetShareToken = shareFidToken.trim();
      var targetStoken = stoken.trim();
      var targetPdirFid = pdirFid.trim();
      var targetPasscode = passcode;
      var pickedName = '';

      if (targetFid.isEmpty) {
        final rootEntries = await NetdiskShareBrowserHelper.listShareDir(
          rawUrl,
          dio,
          passcode: passcode,
          cancelToken: cancelToken,
        );
        if (rootEntries.length == 1 && rootEntries.first['id'] == 'auth-hint') {
          return {'url': '', 'provider': provider, 'error': '${rootEntries.first['title']}'};
        }

        var picked = const <String, dynamic>{};
        for (final e in rootEntries) {
          if (e['isDir'] != true && '${e['fid'] ?? ''}'.trim().isNotEmpty) {
            picked = Map<String, dynamic>.from(e);
            break;
          }
        }
        if (picked.isEmpty) {
          final flattened = await NetdiskShareBrowserHelper.flattenEpisodes(
            rawUrl,
            dio,
            passcode: passcode,
            cancelToken: cancelToken,
          );
          final playlists = flattened['playlists'] is List ? flattened['playlists'] as List : const [];
          if (playlists.isNotEmpty && playlists.first is Map) {
            final eps = playlists.first['episodes'] is List ? playlists.first['episodes'] as List : const [];
            if (eps.isNotEmpty && eps.first is Map) {
              picked = Map<String, dynamic>.from(eps.first as Map);
            }
          }
        }

        targetFid = '${picked['fid'] ?? ''}'.trim();
        targetShareToken = '${picked['shareFidToken'] ?? ''}'.trim();
        targetStoken = '${picked['stoken'] ?? ''}'.trim();
        targetPdirFid = '${picked['pdirFid'] ?? ''}'.trim();
        final pickedPwd = '${picked['pwd'] ?? ''}'.trim();
        if (pickedPwd.isNotEmpty) targetPasscode = pickedPwd;
        pickedName = '${picked['name'] ?? ''}'.trim();
      }
      if (targetFid.isEmpty) {
        return {'url': '', 'provider': provider, 'error': '网盘分享目录中未找到可播放视频文件'};
      }

      final resolved = await NetdiskShareBrowserHelper.resolveFilePlay(
        rawUrl,
        dio,
        fid: targetFid,
        shareFidToken: targetShareToken,
        stoken: targetStoken,
        pdirFid: targetPdirFid,
        passcode: targetPasscode,
        cancelToken: cancelToken,
      );
      final rawStreamUrl = '${resolved['url'] ?? ''}'.trim();
      if (rawStreamUrl.isEmpty) {
        return {
          'url': '',
          'provider': provider,
          'error': '${resolved['error'] ?? '未获取到网盘直链，请重新登录重试'}',
        };
      }
      final hdrs = resolved['headers'] is Map
          ? Map<String, String>.from((resolved['headers'] as Map).map((k, v) => MapEntry('$k', '$v')))
          : <String, String>{'Cookie': cookie, 'Referer': meta.referer};
      final packedUrl = packHeadersIntoUrl(rawStreamUrl, hdrs);
      final packedUrls = <Map<String, dynamic>>[];
      if (resolved['urls'] is List) {
        for (final entry in (resolved['urls'] as List).whereType<Map>()) {
          final u = '${entry['url'] ?? ''}'.trim();
          if (u.isEmpty) continue;
          final eHdrs = entry['headers'] is Map
              ? Map<String, String>.from((entry['headers'] as Map).map((k, v) => MapEntry('$k', '$v')))
              : hdrs;
          packedUrls.add({
            'name': '${entry['name'] ?? entry['label'] ?? ''}'.trim(),
            'url': packHeadersIntoUrl(u, eHdrs),
            'headers': eHdrs,
          });
        }
      }
      return {
        'url': packedUrl,
        if (packedUrls.isNotEmpty) 'urls': packedUrls,
        if (pickedName.isNotEmpty) 'title': pickedName,
        'provider': provider,
        'headers': hdrs,
      };
    } catch (e) {
      return {'url': '', 'provider': provider, 'error': '${meta.title}直链解析异常: $e'};
    }
  }

  static String packHeadersIntoUrl(String rawUrl, Map<String, String> headers) {
    final clean = rawUrl.trim();
    if (clean.isEmpty || clean.contains('@Referer=') || clean.contains('@Cookie=')) return clean;
    final parts = <String>[clean];
    for (final key in const ['Cookie', 'Referer', 'User-Agent', 'Authorization']) {
      final v = (headers[key] ?? '').trim();
      if (v.isNotEmpty) parts.add('$key=$v');
    }
    return parts.join('@');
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
      final batch = await Future.wait<Response<dynamic>>([
        dio.post<dynamic>(
          'https://api.aliyundrive.com/v2/file/get_share_link_download_url',
          data: {'share_id': shareId, 'file_id': fileId, 'expire_sec': 600},
          cancelToken: cancelToken,
          options: Options(headers: authHdrs, validateStatus: (_) => true),
        ),
        dio.post<dynamic>(
          'https://api.aliyundrive.com/v2/file/get_share_link_video_preview_play_info',
          data: {'share_id': shareId, 'file_id': fileId, 'category': 'live_transcoding'},
          cancelToken: cancelToken,
          options: Options(headers: authHdrs, validateStatus: (_) => true),
        ),
      ]);
      final dlMap = _decodeMap(batch[0].data);
      final origUrl = '${dlMap['download_url'] ?? dlMap['url'] ?? ''}'.trim();
      final pvInfo = _decodeMap(batch[1].data)['video_preview_play_info'];
      final taskList = pvInfo is Map && pvInfo['live_transcoding_task_list'] is List
          ? (pvInfo['live_transcoding_task_list'] as List).whereType<Map>()
          : const <Map>[];
      const tplMap = {'4K': (6, '4K'), 'UHD': (6, '4K'), 'QHD': (5, '2K'), 'FHD': (4, '1080P'), 'HD': (3, '720P'), 'SD': (2, '480P'), 'LD': (1, '360P')};
      final seenUrls = <String>{};
      final transcodes = <({String label, String url, int rank})>[];
      for (final t in taskList) {
        final u = '${t['url'] ?? ''}'.trim();
        if (u.isEmpty || !seenUrls.add(u)) continue;
        final tid = '${t['template_id'] ?? ''}'.trim().toUpperCase();
        final m = tplMap[tid];
        transcodes.add((label: m?.$2 ?? (tid.isNotEmpty ? tid : '转码'), url: u, rank: m?.$1 ?? 0));
      }
      transcodes.sort((a, b) => b.rank.compareTo(a.rank));
      final rawUrl = transcodes.isNotEmpty ? transcodes.first.url : origUrl;
      if (rawUrl.isEmpty) {
        return {'url': '', 'provider': 'alipan', 'error': '${dlMap['message'] ?? '未获取到阿里云盘直链'}'};
      }
      final playHdrs = {'Referer': meta.referer};
      final urls = <Map<String, dynamic>>[
        for (final t in transcodes) {'name': t.label, 'url': '${t.url}@Referer=${meta.referer}', 'headers': playHdrs},
        if (origUrl.isNotEmpty) {'name': '原画', 'url': '$origUrl@Referer=${meta.referer}', 'headers': playHdrs},
      ];
      return {
        'url': '$rawUrl@Referer=${meta.referer}',
        if (urls.isNotEmpty) 'urls': urls,
        'title': '${picked['name'] ?? ''}'.trim(),
        'provider': 'alipan',
        'headers': playHdrs,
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
