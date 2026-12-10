import 'dart:async' show unawaited;
import 'package:dio/dio.dart';
import 'netdisk_account_store.dart';
import 'netdisk_share_browser_helper.dart';
import 'netdisk_share_resolver.dart';

/// 夸克 / UC 网盘分享单文件直链提取、临时转存与 token 失配自愈助手
class NetdiskQuarkPlayHelper {
  NetdiskQuarkPlayHelper._();

  static Future<Map<String, dynamic>> resolveFilePlay(
    String rawUrl,
    Dio dio, {
    required String fid,
    String shareFidToken = '',
    String stoken = '',
    String pdirFid = '',
    String passcode = '',
    bool preferOriginal = false,
    CancelToken? cancelToken,
  }) async {
    final cleanFid = fid.trim();
    if (cleanFid.isEmpty) {
      return NetdiskShareResolver.resolveSharePlay(rawUrl, dio, passcode: passcode, cancelToken: cancelToken);
    }
    final hadCallerStoken = stoken.trim().isNotEmpty;
    var ctx = await NetdiskShareBrowserHelper.prepareQuarkLikeContext(
      rawUrl,
      dio,
      passcode: passcode,
      stoken: stoken,
      cancelToken: cancelToken,
    );
    if (ctx.error != null) return {'url': '', 'error': ctx.error!};

    final workHeaders = Map<String, String>.from(ctx.headers);
    final initialCookie = workHeaders['Cookie'] ?? '';
    await _flushAuthCookie(dio, ctx.apiBase, ctx.pr, workHeaders, cancelToken);

    // share_fid_token 与当次 stoken 强绑定；未传入 stoken 或 token 为空时先用同源 stoken 刷新一遍
    var effectiveShareToken = shareFidToken.trim();
    if (!hadCallerStoken || effectiveShareToken.isEmpty) {
      final refreshed = await _findFreshShareFidToken(
        dio: dio,
        ctx: ctx,
        headers: workHeaders,
        targetFid: cleanFid,
        pdirFid: pdirFid,
        cancelToken: cancelToken,
      );
      if (refreshed.isNotEmpty) effectiveShareToken = refreshed;
    }

    var dlMap = await _postDownload(dio, ctx.apiBase, ctx.pr, workHeaders, cleanFid, effectiveShareToken, cancelToken);
    var downloadUrl = _extractDownloadUrl(dlMap);
    var transcodeTracks = (downloadUrl.isNotEmpty || effectiveShareToken.isEmpty)
        ? await _fetchTranscodeTracks(dio, ctx.apiBase, ctx.pr, workHeaders, cleanFid, cancelToken)
        : <({String label, String url, int rank})>[];
    var saveErr = '';

    if ((downloadUrl.isEmpty || (!preferOriginal && transcodeTracks.isEmpty && effectiveShareToken.isNotEmpty)) &&
        transcodeTracks.isEmpty) {
      var saved = await _saveShareFileToDrive(
        dio: dio,
        apiBase: ctx.apiBase,
        pr: ctx.pr,
        headers: workHeaders,
        shareId: ctx.shareId,
        stoken: ctx.stoken,
        fid: cleanFid,
        shareFidToken: effectiveShareToken,
        cancelToken: cancelToken,
      );
      if (saved.fid.isEmpty && _looksLikeTokenMismatch(saved.error)) {
        final freshCtx = await NetdiskShareBrowserHelper.prepareQuarkLikeContext(
          rawUrl,
          dio,
          passcode: passcode,
          stoken: '',
          cancelToken: cancelToken,
        );
        if (freshCtx.error == null) {
          ctx = freshCtx;
          if ((ctx.headers['Cookie'] ?? '').isNotEmpty) workHeaders['Cookie'] = ctx.headers['Cookie']!;
          final refreshedToken = await _findFreshShareFidToken(
            dio: dio,
            ctx: ctx,
            headers: workHeaders,
            targetFid: cleanFid,
            pdirFid: pdirFid,
            cancelToken: cancelToken,
          );
          if (refreshedToken.isNotEmpty) effectiveShareToken = refreshedToken;
          saved = await _saveShareFileToDrive(
            dio: dio,
            apiBase: ctx.apiBase,
            pr: ctx.pr,
            headers: workHeaders,
            shareId: ctx.shareId,
            stoken: ctx.stoken,
            fid: cleanFid,
            shareFidToken: effectiveShareToken,
            cancelToken: cancelToken,
          );
        }
      }
      saveErr = saved.error;
      if (saved.fid.isNotEmpty) {
        final directFallbackUrl = downloadUrl;
        dlMap = const {};
        for (var attempt = 0; attempt < 2; attempt++) {
          if (attempt > 0) await Future<void>.delayed(const Duration(milliseconds: 600));
          final batch = await Future.wait<dynamic>([
            _postDownload(dio, ctx.apiBase, ctx.pr, workHeaders, saved.fid, '', cancelToken),
            _fetchTranscodeTracks(dio, ctx.apiBase, ctx.pr, workHeaders, saved.fid, cancelToken),
          ]);
          dlMap = batch[0] as Map<String, dynamic>;
          final nextDl = _extractDownloadUrl(dlMap);
          if (nextDl.isNotEmpty) downloadUrl = nextDl;
          final nextTracks = batch[1] as List<({String label, String url, int rank})>;
          if (nextTracks.isNotEmpty) transcodeTracks = nextTracks;
          if (transcodeTracks.isNotEmpty || (downloadUrl.isNotEmpty && attempt > 0)) break;
        }
        if (downloadUrl.isEmpty && directFallbackUrl.isNotEmpty) downloadUrl = directFallbackUrl;
        await _deleteTempSavedFile(dio, ctx.apiBase, ctx.pr, workHeaders, saved.fid);
      }
    }

    final finalCookie = workHeaders['Cookie'] ?? '';
    if (finalCookie.isNotEmpty && finalCookie != initialCookie) {
      unawaited(NetdiskAccountStore.refreshCookieIfPersisted(ctx.provider, finalCookie));
    }

    final taggedOriginal = _appendFastPlayTag(downloadUrl);
    if (transcodeTracks.isEmpty && taggedOriginal.isEmpty) {
      final rawDlErr = dlMap['message']?.toString() ?? '';
      final errMsg = saveErr.isNotEmpty
          ? saveErr
          : (rawDlErr.isNotEmpty ? rawDlErr : '直链提取失败，请检查网盘登录状态');
      return {'url': '', 'provider': ctx.provider, 'error': errMsg};
    }

    final playHeaders = <String, String>{
      'Cookie': finalCookie,
      'Referer': workHeaders['Referer'] ?? '',
      'User-Agent': 'LogStatistic',
    };
    final candidates = <Map<String, dynamic>>[
      for (final t in transcodeTracks) {'name': t.label, 'url': t.url, 'headers': playHeaders},
      if (taggedOriginal.isNotEmpty) {'name': '原画', 'url': taggedOriginal, 'headers': playHeaders},
    ];
    final primaryUrl = (preferOriginal && taggedOriginal.isNotEmpty)
        ? taggedOriginal
        : (transcodeTracks.isNotEmpty ? transcodeTracks.first.url : taggedOriginal);
    return {
      'url': primaryUrl,
      if (candidates.isNotEmpty) 'urls': candidates,
      'provider': ctx.provider,
      'headers': playHeaders,
    };
  }

  static Future<void> _flushAuthCookie(
    Dio dio,
    String apiBase,
    String pr,
    Map<String, String> headers,
    CancelToken? cancelToken,
  ) async {
    try {
      final resp = await dio.get<dynamic>(
        '$apiBase/1/clouddrive/auth/pc/flush?pr=$pr&fr=pc&uc_param_str=',
        cancelToken: cancelToken,
        options: Options(
          headers: headers,
          sendTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 4),
          validateStatus: (_) => true,
        ),
      );
      _mergeSetCookiesIntoHeaders(resp, headers);
    } catch (_) {}
  }

  static void _mergeSetCookiesIntoHeaders(Response<dynamic> resp, Map<String, String> headers) {
    final setCookies = resp.headers['set-cookie'];
    if (setCookies == null || setCookies.isEmpty) return;
    final jar = <String, String>{};
    final order = <String>[];
    final current = (headers['Cookie'] ?? '').trim();
    for (final part in current.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      final k = part.substring(0, idx).trim();
      final v = part.substring(idx + 1).trim();
      if (k.isEmpty) continue;
      if (!jar.containsKey(k)) order.add(k);
      jar[k] = v;
    }
    for (final line in setCookies) {
      final semi = line.indexOf(';');
      final kv = semi >= 0 ? line.substring(0, semi) : line;
      final eq = kv.indexOf('=');
      if (eq <= 0) continue;
      final k = kv.substring(0, eq).trim();
      final v = kv.substring(eq + 1).trim();
      if (k.isEmpty || v.isEmpty) continue;
      if (!jar.containsKey(k)) order.add(k);
      jar[k] = v;
    }
    if (order.isNotEmpty) {
      headers['Cookie'] = order.map((k) => '$k=${jar[k]}').join('; ');
    }
  }

  static bool _looksLikeTokenMismatch(String error) {
    final lower = error.toLowerCase();
    return lower.contains('token') || error.contains('失效') || error.contains('过期');
  }

  static Future<String> _findFreshShareFidToken({
    required Dio dio,
    required QuarkLikeShareContext ctx,
    required Map<String, String> headers,
    required String targetFid,
    required String pdirFid,
    CancelToken? cancelToken,
  }) async {
    final queue = <String>[
      if (pdirFid.trim().isNotEmpty) pdirFid.trim(),
      if (pdirFid.trim() != '0') '0',
    ];
    final visited = <String>{};
    var dirReads = 0;
    while (queue.isNotEmpty && dirReads < 25) {
      final dirId = queue.removeAt(0);
      if (!visited.add(dirId)) continue;
      dirReads++;
      final entries = await NetdiskShareBrowserHelper.fetchDirEntries(
        dio: dio,
        apiBase: ctx.apiBase,
        pr: ctx.pr,
        headers: headers,
        shareId: ctx.shareId,
        stoken: ctx.stoken,
        pdirFid: dirId,
        sort: 'file_type:asc,file_name:asc',
        cancelToken: cancelToken,
      );
      for (final f in entries) {
        final fId = '${f['fid'] ?? ''}'.trim();
        if (fId == targetFid) {
          final tk = '${f['share_fid_token'] ?? ''}'.trim();
          if (tk.isNotEmpty) return tk;
        }
        if (f['dir'] == true && fId.isNotEmpty && !visited.contains(fId)) {
          queue.add(fId);
        }
      }
    }
    return '';
  }

  static Future<Map<String, dynamic>> _postDownload(
    Dio dio,
    String apiBase,
    String pr,
    Map<String, String> headers,
    String fid,
    String shareFidToken,
    CancelToken? cancelToken,
  ) async {
    final resp = await dio.post<dynamic>(
      '$apiBase/1/clouddrive/file/download?pr=$pr&fr=pc',
      data: {
        'fids': [fid],
        if (shareFidToken.isNotEmpty) 'fids_token': [shareFidToken],
      },
      cancelToken: cancelToken,
      options: Options(headers: headers, validateStatus: (_) => true),
    );
    _mergeSetCookiesIntoHeaders(resp, headers);
    return NetdiskShareBrowserHelper.decodeMap(resp.data);
  }

  static String _extractDownloadUrl(Map<String, dynamic> dlMap) {
    final dlList = dlMap['data'] is List ? (dlMap['data'] as List).whereType<Map>().toList() : const <Map>[];
    return dlList.isNotEmpty ? '${dlList.first['download_url'] ?? ''}'.trim() : '';
  }

  static Future<void> _deleteTempSavedFile(
    Dio dio,
    String apiBase,
    String pr,
    Map<String, String> headers,
    String fid,
  ) async {
    if (fid.trim().isEmpty) return;
    try {
      await dio.post<dynamic>(
        '$apiBase/1/clouddrive/file/delete?pr=$pr&fr=pc',
        data: {'action_type': 2, 'filelist': [fid], 'exclude_fids': const []},
        options: Options(headers: headers, validateStatus: (_) => true),
      );
    } catch (_) {}
  }

  static Future<({String fid, String error})> _saveShareFileToDrive({
    required Dio dio,
    required String apiBase,
    required String pr,
    required Map<String, String> headers,
    required String shareId,
    required String stoken,
    required String fid,
    required String shareFidToken,
    CancelToken? cancelToken,
  }) async {
    final saveResp = await dio.post<dynamic>(
      '$apiBase/1/clouddrive/share/sharepage/save?pr=$pr&fr=pc',
      data: {
        'fid_list': [fid],
        if (shareFidToken.isNotEmpty) 'fid_token_list': [shareFidToken],
        'to_pdir_fid': '0',
        'pwd_id': shareId,
        'stoken': stoken,
        'pdir_fid': '0',
        'pdir_save_all': false,
        'exclude_fids': const [],
        'scene': 'link',
      },
      cancelToken: cancelToken,
      options: Options(headers: headers, validateStatus: (_) => true),
    );
    final saveMap = NetdiskShareBrowserHelper.decodeMap(saveResp.data);
    final data = saveMap['data'] is Map ? saveMap['data'] as Map : const {};
    final taskId = '${data['task_id'] ?? ''}'.trim();
    if (taskId.isEmpty) {
      return (fid: '', error: '${saveMap['message'] ?? '转存失败'}'.trim());
    }
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      final taskResp = await dio.get<dynamic>(
        '$apiBase/1/clouddrive/task?pr=$pr&fr=pc&task_id=$taskId&retry_index=$i',
        cancelToken: cancelToken,
        options: Options(headers: headers, validateStatus: (_) => true),
      );
      final taskMap = NetdiskShareBrowserHelper.decodeMap(taskResp.data);
      final tData = taskMap['data'] is Map ? taskMap['data'] as Map : const {};
      final isDone = '${tData['status'] ?? ''}' == '2';
      if (!isDone) continue;
      final saveAs = tData['save_as'] is Map ? tData['save_as'] as Map : const {};
      final fids = saveAs['save_as_top_fids'] is List ? saveAs['save_as_top_fids'] as List : const [];
      await Future<void>.delayed(const Duration(milliseconds: 450));
      if (fids.isNotEmpty && '${fids.first}'.trim().isNotEmpty) {
        return (fid: '${fids.first}'.trim(), error: '');
      }
      final fList = saveAs['file_list'] is List ? saveAs['file_list'] as List : const [];
      if (fList.isNotEmpty && fList.first is Map && '${fList.first['fid'] ?? ''}'.trim().isNotEmpty) {
        return (fid: '${fList.first['fid']}'.trim(), error: '');
      }
      break;
    }
    return (fid: '', error: '转存任务超时或未返回文件ID');
  }

  static String _appendFastPlayTag(String rawUrl) {
    final clean = rawUrl.trim();
    if (clean.isEmpty || clean.contains('#fastPlayMode#')) return clean;
    return '$clean#fastPlayMode##threads=8#';
  }

  static Future<List<({String label, String url, int rank})>> _fetchTranscodeTracks(
    Dio dio,
    String apiBase,
    String pr,
    Map<String, String> headers,
    String fid,
    CancelToken? cancelToken,
  ) async {
    try {
      final resp = await dio.post<dynamic>(
        '$apiBase/1/clouddrive/file/v2/play?pr=$pr&fr=pc',
        data: {'fid': fid, 'resolutions': 'normal,low,high,super,2k,4k', 'supports': 'fmp4,m3u8'},
        cancelToken: cancelToken,
        options: Options(headers: headers, validateStatus: (_) => true),
      );
      final map = NetdiskShareBrowserHelper.decodeMap(resp.data);
      _mergeSetCookiesIntoHeaders(resp, headers);
      final data = map['data'] is Map ? map['data'] as Map : const {};
      final vList = data['video_list'] is List ? (data['video_list'] as List).whereType<Map>().toList() : const <Map>[];
      const order = {'4k': (6, '4K'), '2k': (5, '2K'), 'super': (4, '超清'), 'high': (3, '高清'), 'normal': (2, '普清'), 'low': (1, '流畅')};
      final seenUrls = <String>{};
      final tracks = <({String label, String url, int rank})>[];
      for (final v in vList) {
        if (v['accessable'] == false) continue;
        final info = v['video_info'] is Map ? v['video_info'] as Map : const {};
        final u = '${info['url'] ?? ''}'.trim();
        if (u.isEmpty || !seenUrls.add(u)) continue;
        final resKey = '${v['resolution'] ?? ''}'.trim().toLowerCase();
        final meta = order[resKey];
        tracks.add((label: meta?.$2 ?? (resKey.isNotEmpty ? resKey.toUpperCase() : '转码'), url: u, rank: meta?.$1 ?? 0));
      }
      tracks.sort((a, b) => b.rank.compareTo(a.rank));
      return tracks;
    } catch (_) {
      return const [];
    }
  }
}
