import 'dart:convert';
import 'package:dio/dio.dart';
import 'netdisk_account_store.dart';
import 'netdisk_share_resolver.dart';

/// 夸克 / UC 网盘分享目录递归浏览、剧集自动展平清洗与指定文件直链解析
class NetdiskShareBrowserHelper {
  NetdiskShareBrowserHelper._();

  static const String _browserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0.0.0 Safari/537.36';
  static final RegExp _videoExtRe = RegExp(
    r'\.(mp4|mkv|ts|m2ts|mov|avi|flv|webm|m4v|rmvb|rm|wmv|mpg|mpeg|3gp|vob|iso|strm)$',
    caseSensitive: false,
  );
  static final RegExp _nonVideoExtRe = RegExp(
    r'\.(srt|ass|ssa|vtt|sub|idx|nfo|jpg|jpeg|png|webp|txt|url|html|zip|rar|7z)$',
    caseSensitive: false,
  );
  static final RegExp _skipAdDirRe = RegExp(r'(更多资源|公众号|加群|防失联|广告)');
  static final RegExp _resNoiseRe = RegExp(r'(?:4k|2160p|1080p|720p|480p|[xh]\.?26[45])', caseSensitive: false);

  static Future<List<Map<String, dynamic>>> listShareDir(
    String rawUrl,
    Dio dio, {
    String passcode = '',
    String folderId = '0',
    String stoken = '',
    String sort = 'file_type:asc,file_name:asc',
    CancelToken? cancelToken,
  }) async {
    final ctx = await _prepareQuarkLikeContext(rawUrl, dio, passcode: passcode, stoken: stoken, cancelToken: cancelToken);
    if (ctx.error != null) {
      return [
        {'id': 'auth-hint', 'name': ctx.error!, 'title': ctx.error!, 'subtitle': '请先在「网盘服务」完成登录', 'badge': '需登录', 'isDir': false, 'url': rawUrl},
      ];
    }
    final cleanFid = folderId.trim().isEmpty ? '0' : folderId.trim();
    var rows = await _fetchDirEntries(
      dio: dio, apiBase: ctx.apiBase, pr: ctx.pr, headers: ctx.headers,
      shareId: ctx.shareId, stoken: ctx.stoken,
      pdirFid: cleanFid, sort: sort, cancelToken: cancelToken,
    );
    if (cleanFid == '0' && rows.length == 1 && rows.first['dir'] == true) {
      final childFid = '${rows.first['fid'] ?? ''}'.trim();
      if (childFid.isNotEmpty) {
        final subRows = await _fetchDirEntries(
          dio: dio, apiBase: ctx.apiBase, pr: ctx.pr, headers: ctx.headers,
          shareId: ctx.shareId, stoken: ctx.stoken,
          pdirFid: childFid, sort: sort, cancelToken: cancelToken,
        );
        if (subRows.isNotEmpty) rows = subRows;
      }
    }

    return rows.map((f) {
      final isDir = f['dir'] == true;
      final fid = '${f['fid'] ?? ''}'.trim();
      final name = '${f['file_name'] ?? '未命名'}'.trim();
      final shareFidToken = '${f['share_fid_token'] ?? ''}'.trim();
      final sizeBytes = int.tryParse('${f['size'] ?? 0}') ?? 0;
      final sizeLabel = isDir ? '文件夹' : _formatSize(sizeBytes);
      return {
        'id': fid,
        'name': name,
        'isDir': isDir,
        'title': isDir ? '📁 $name' : '🎬 $name',
        'subtitle': sizeLabel,
        'badge': isDir ? '目录' : '视频',
        'size': sizeBytes,
        'fid': fid,
        'shareFidToken': shareFidToken,
        'folderId': fid,
        'stoken': ctx.stoken,
        'url': rawUrl,
        'pwd': ctx.passcode,
        'provider': ctx.provider,
      };
    }).toList();
  }

  /// 递归遍历网盘分享子文件夹，按目录分组清洗出标准 DetailPayload（免用户手动点多层文件夹）
  static Future<Map<String, dynamic>> flattenEpisodes(
    String rawUrl,
    Dio dio, {
    String passcode = '',
    String title = '',
    int maxDepth = 5,
    int maxFolders = 60,
    CancelToken? cancelToken,
  }) async {
    final ctx = await _prepareQuarkLikeContext(rawUrl, dio, passcode: passcode, cancelToken: cancelToken);
    if (ctx.error != null) {
      return {
        'title': title.isNotEmpty ? title : '网盘剧集清洗',
        'summary': ctx.error!,
        'playlists': const [],
        'error': ctx.error!,
      };
    }

    final seenFids = <String>{};
    final allEpisodes = <Map<String, dynamic>>[];
    var visitedFolders = 0;

    Future<void> walk(String pdirFid, int depth) async {
      if (depth > maxDepth || visitedFolders >= maxFolders) return;
      visitedFolders++;
      final entries = await _fetchDirEntries(
        dio: dio,
        apiBase: ctx.apiBase,
        pr: ctx.pr,
        headers: ctx.headers,
        shareId: ctx.shareId,
        stoken: ctx.stoken,
        pdirFid: pdirFid,
        sort: 'file_type:asc,file_name:asc',
        cancelToken: cancelToken,
      );
      for (final f in entries) {
        final isDir = f['dir'] == true;
        final fid = '${f['fid'] ?? ''}'.trim();
        final name = '${f['file_name'] ?? ''}'.trim();
        if (isDir) {
          if (fid.isNotEmpty && depth < maxDepth && visitedFolders < maxFolders && !_skipAdDirRe.hasMatch(name)) {
            await walk(fid, depth + 1);
          }
          continue;
        }
        final isVideo = f['category'] == 1 || f['category'] == '1' || _videoExtRe.hasMatch(name);
        if (fid.isEmpty || !isVideo || _nonVideoExtRe.hasMatch(name) || !seenFids.add(fid)) continue;
        allEpisodes.add({
          'name': _cleanEpisodeName(name),
          'rawName': name,
          'url': rawUrl,
          'fid': fid,
          'shareFidToken': '${f['share_fid_token'] ?? ''}'.trim(),
          'stoken': ctx.stoken,
          'pwd': ctx.passcode,
          'provider': ctx.provider,
        });
      }
    }

    final rootLabel = ctx.shareTitle.isNotEmpty ? ctx.shareTitle : (title.isNotEmpty ? title : '默认目录');
    await walk('0', 0);
    allEpisodes.sort((a, b) => _naturalCompare('${a['rawName'] ?? a['name']}', '${b['rawName'] ?? b['name']}'));

    final playlists = allEpisodes.isEmpty
        ? const <Map<String, dynamic>>[]
        : [
            {'name': '全集列表', 'episodes': allEpisodes},
          ];
    final totalCount = allEpisodes.length;
    return {
      'title': title.isNotEmpty ? title : rootLabel,
      'summary': '已全量扫描 $visitedFolders 个目录，统一清洗出 $totalCount 集可播放视频',
      'playlists': playlists,
    };
  }

  /// 解析指定 `fid` + `shareFidToken` 的直链播放地址
  static Future<Map<String, dynamic>> resolveFilePlay(
    String rawUrl,
    Dio dio, {
    required String fid,
    String shareFidToken = '',
    String stoken = '',
    String passcode = '',
    CancelToken? cancelToken,
  }) async {
    if (fid.trim().isEmpty) {
      return NetdiskShareResolver.resolveSharePlay(rawUrl, dio, passcode: passcode, cancelToken: cancelToken);
    }
    final ctx = await _prepareQuarkLikeContext(rawUrl, dio, passcode: passcode, stoken: stoken, cancelToken: cancelToken);
    if (ctx.error != null) return {'url': '', 'error': ctx.error!};

    var dlMap = await _postDownload(dio, ctx.apiBase, ctx.pr, ctx.headers, fid.trim(), shareFidToken.trim(), cancelToken);
    var downloadUrl = _extractDownloadUrl(dlMap);
    var saveErr = '';
    if (downloadUrl.isEmpty) {
      final saved = await _saveShareFileToDrive(
        dio: dio,
        apiBase: ctx.apiBase,
        pr: ctx.pr,
        headers: ctx.headers,
        shareId: ctx.shareId,
        stoken: ctx.stoken,
        fid: fid.trim(),
        shareFidToken: shareFidToken.trim(),
        cancelToken: cancelToken,
      );
      saveErr = saved.error;
      if (saved.fid.isNotEmpty) {
        for (var attempt = 0; attempt < 2; attempt++) {
          if (attempt > 0) await Future<void>.delayed(const Duration(milliseconds: 600));
          dlMap = await _postDownload(dio, ctx.apiBase, ctx.pr, ctx.headers, saved.fid, '', cancelToken);
          downloadUrl = _extractDownloadUrl(dlMap);
          if (downloadUrl.isEmpty) {
            downloadUrl = await _fetchTranscodePlayUrl(dio, ctx.apiBase, ctx.pr, ctx.headers, saved.fid, cancelToken);
          }
          if (downloadUrl.isNotEmpty) break;
        }
        await _deleteTempSavedFile(dio, ctx.apiBase, ctx.pr, ctx.headers, saved.fid);
      }
    }
    if (downloadUrl.isEmpty) {
      final errMsg = saveErr.isNotEmpty ? saveErr : (dlMap['message']?.toString() ?? '直链提取失败，请检查网盘登录状态');
      return {'url': '', 'provider': ctx.provider, 'error': errMsg};
    }
    return {
      'url': downloadUrl,
      'provider': ctx.provider,
      'headers': {'Cookie': ctx.headers['Cookie'] ?? '', 'Referer': ctx.headers['Referer'] ?? '', 'User-Agent': _browserUa},
    };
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
    return _decodeMap(resp.data);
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
    final saveMap = _decodeMap(saveResp.data);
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
      final taskMap = _decodeMap(taskResp.data);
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

  static Future<String> _fetchTranscodePlayUrl(
    Dio dio,
    String apiBase,
    String pr,
    Map<String, String> headers,
    String fid,
    CancelToken? cancelToken,
  ) async {
    final resp = await dio.post<dynamic>(
      '$apiBase/1/clouddrive/file/v2/play?pr=$pr&fr=pc',
      data: {'fid': fid, 'resolutions': 'normal,low,high,super,2k,4k', 'supports': 'fmp4,m3u8'},
      cancelToken: cancelToken,
      options: Options(headers: headers, validateStatus: (_) => true),
    );
    final map = _decodeMap(resp.data);
    final data = map['data'] is Map ? map['data'] as Map : const {};
    final vList = data['video_list'] is List ? (data['video_list'] as List).whereType<Map>().toList() : const <Map>[];
    for (final v in vList) {
      final info = v['video_info'] is Map ? v['video_info'] as Map : const {};
      final u = '${info['url'] ?? ''}'.trim();
      if (u.isNotEmpty) return u;
    }
    return '';
  }

  static Future<
      ({
        String provider,
        String apiBase,
        String pr,
        String shareId,
        String passcode,
        String stoken,
        String shareTitle,
        Map<String, String> headers,
        String? error,
      })> _prepareQuarkLikeContext(
    String rawUrl,
    Dio dio, {
    String passcode = '',
    String stoken = '',
    CancelToken? cancelToken,
  }) async {
    final provider = NetdiskShareResolver.detectProvider(rawUrl) ?? 'quark';
    final extracted = NetdiskShareResolver.extractShareParams(rawUrl, passcode: passcode);
    if (extracted.shareId.isEmpty) {
      return (provider: provider, apiBase: '', pr: '', shareId: '', passcode: '', stoken: '', shareTitle: '', headers: const <String, String>{}, error: '无法识别网盘分享 ID');
    }
    final meta = NetdiskAccountStore.metaOf(provider);
    final cookie = await NetdiskAccountStore.getCredential(provider);
    if (cookie.isEmpty) {
      return (provider: provider, apiBase: '', pr: '', shareId: extracted.shareId, passcode: extracted.passcode, stoken: '', shareTitle: '', headers: const <String, String>{}, error: '尚未登录${meta.title}，请先在「网盘服务」登录账号');
    }
    final apiBase = provider == 'uc' ? 'https://pc-api.uc.cn' : 'https://drive-pc.quark.cn';
    final pr = provider == 'uc' ? 'UCBrowser' : 'ucpro';
    final headers = <String, String>{'Cookie': cookie, 'User-Agent': _browserUa, 'Referer': meta.referer, 'Content-Type': 'application/json'};
    var effectiveStoken = stoken.trim();
    var shareTitle = '';
    if (effectiveStoken.isEmpty) {
      final tokenResp = await dio.post<dynamic>(
        '$apiBase/1/clouddrive/share/sharepage/token?pr=$pr&fr=pc',
        data: {'pwd_id': extracted.shareId, 'passcode': extracted.passcode},
        cancelToken: cancelToken,
        options: Options(headers: headers, validateStatus: (_) => true),
      );
      final tokenMap = _decodeMap(tokenResp.data);
      final dataMap = tokenMap['data'] is Map ? Map<String, dynamic>.from(tokenMap['data']) : const <String, dynamic>{};
      effectiveStoken = '${dataMap['stoken'] ?? ''}'.trim();
      shareTitle = '${dataMap['title'] ?? ''}'.trim();
      if (effectiveStoken.isEmpty) {
        return (provider: provider, apiBase: apiBase, pr: pr, shareId: extracted.shareId, passcode: extracted.passcode, stoken: '', shareTitle: '', headers: headers, error: tokenMap['message']?.toString() ?? '获取分享令牌失败');
      }
    }
    return (provider: provider, apiBase: apiBase, pr: pr, shareId: extracted.shareId, passcode: extracted.passcode, stoken: effectiveStoken, shareTitle: shareTitle, headers: headers, error: null);
  }

  static Future<List<Map<String, dynamic>>> _fetchDirEntries({
    required Dio dio,
    required String apiBase,
    required String pr,
    required Map<String, String> headers,
    required String shareId,
    required String stoken,
    required String pdirFid,
    required String sort,
    CancelToken? cancelToken,
  }) async {
    final allRows = <Map<String, dynamic>>[];
    for (var page = 1; page <= 10; page++) {
      final resp = await dio.get<dynamic>(
        '$apiBase/1/clouddrive/share/sharepage/detail',
        queryParameters: {
          'pr': pr, 'fr': 'pc', 'pwd_id': shareId, 'stoken': stoken,
          'pdir_fid': pdirFid, '_page': page, '_size': 100, '_sort': sort,
        },
        cancelToken: cancelToken,
        options: Options(headers: headers, validateStatus: (_) => true),
      );
      final map = _decodeMap(resp.data);
      final raw = (map['data'] is Map && map['data']['list'] is List) ? map['data']['list'] as List : const [];
      final batch = raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      allRows.addAll(batch);
      if (batch.length < 100) break;
    }
    return allRows;
  }

  static Map<String, dynamic> _decodeMap(dynamic raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return const {};
  }

  static String _formatSize(int bytes) {
    if (bytes <= 0) return '未知大小';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var val = bytes.toDouble();
    var idx = 0;
    while (val >= 1024 && idx < units.length - 1) {
      val /= 1024;
      idx++;
    }
    return '${val.toStringAsFixed(idx == 0 ? 0 : 1)} ${units[idx]}';
  }

  static String _cleanEpisodeName(String raw) {
    final base = raw.replaceAll(RegExp(r'\.[A-Za-z0-9]{2,5}$'), '').trim();
    final q = RegExp(r'(?:4k|2160p|hdr|dv)', caseSensitive: false).hasMatch(base)
        ? ' · 4K'
        : (RegExp(r'1080p', caseSensitive: false).hasMatch(base) ? ' · 1080P' : '');
    final c = base.replaceAll(_resNoiseRe, ' ');
    final m = RegExp(r'(?:S\d{1,2}E(\d+)|(?:EP?|第)(\d+)[集话期]?|(?:^|[\s._-])(\d{1,4})(?:$|[\s._-]))', caseSensitive: false).firstMatch(c);
    final numStr = m?.group(1) ?? m?.group(2) ?? m?.group(3);
    if (numStr != null && numStr.isNotEmpty) {
      return '第${numStr.padLeft(2, '0')}集$q';
    }
    return base.replaceAll(RegExp(r'\s*(?:SDR\+|AVC[-_ ]?\w+|HEVC|H\.?26[45]|x26[45])\s*', caseSensitive: false), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static int _naturalCompare(String a, String b) {
    final cleanA = a.replaceAll(_resNoiseRe, ' ');
    final cleanB = b.replaceAll(_resNoiseRe, ' ');
    final reg = RegExp(r'(?:S\d{1,2}E|EP?|第)(\d+)|(?:^|[\s._-])(\d{1,4})(?:$|[\s._-])', caseSensitive: false);
    final mA = reg.firstMatch(cleanA);
    final mB = reg.firstMatch(cleanB);
    final nA = int.tryParse(mA?.group(1) ?? mA?.group(2) ?? '');
    final nB = int.tryParse(mB?.group(1) ?? mB?.group(2) ?? '');
    if (nA != null && nB != null) {
      final diff = nA.compareTo(nB);
      if (diff != 0) return diff;
    } else if (nA != null || nB != null) {
      return nA != null ? -1 : 1;
    }
    return a.compareTo(b);
  }
}
