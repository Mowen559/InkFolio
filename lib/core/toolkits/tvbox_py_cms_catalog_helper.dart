import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import '../dsl/dsl_expression_and_extractors.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../engine/python/hiker_python_runner.dart';
import '../engine/python/tvbox_spider_adapter.dart';
import 'dsl_hiker_catalog_normalizer.dart';
import 'dsl_resource_pack_store.dart';
import 'netdisk_account_store.dart';
import 'netdisk_share_resolver.dart';
import 'neutral_worker_runtime_bridge.dart';
import 'subscription_url_classifier.dart';
import 'toolkit_models.dart';
import 'tvbox_live_parser.dart';

/// TVBox Python 与 CMS 站源四段式目录执行辅助器
class TvboxPyCmsCatalogHelper {
  TvboxPyCmsCatalogHelper._();

  /// 解析 `tvbox_py` 的实际可执行路径：支持相对路径依订阅包补全、远端 `.py` 自动缓存、以及 `PyHub/py` 沙箱同名兜底
  static Future<({String? pyPath, String? error})> resolveExecutablePyPath(
    ToolkitResourceEntry entry,
    Dio dio, {
    CancelToken? cancelToken,
    String? sandboxRootOverride,
  }) async {
    var raw = entry.baseUrl.trim();
    if (raw.isEmpty) return (pyPath: null, error: '未配置 Python 脚本路径');

    final lower = raw.toLowerCase();
    final isRemote = lower.startsWith('http://') || lower.startsWith('https://');
    final isAbsLocal = raw.startsWith('/') || RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(raw);
    if (!isRemote && !isAbsLocal && entry.packId.trim().isNotEmpty) {
      final pack = await DslResourcePackStore.findById(entry.packId);
      final subUrl = pack?.subscriptionUrl.trim() ?? '';
      if (subUrl.isNotEmpty) {
        final subRemote = subUrl.startsWith('http://') || subUrl.startsWith('https://');
        raw = TvBoxLiveParser.resolveTvBoxResourcePath(
          raw,
          sourceUrl: subRemote ? subUrl : null,
          baseDir: subRemote ? null : p.dirname(subUrl),
        );
      }
    }

    final rootFallback = sandboxRootOverride?.trim().isNotEmpty == true
        ? sandboxRootOverride!.trim()
        : (EngineFileSystemBridge.persistentRootDirectory ?? Directory.systemTemp.path);
    final postLower = raw.toLowerCase();
    if (postLower.startsWith('http://') || postLower.startsWith('https://')) {
      final cleanName = p.basename(raw.split('?').first).trim();
      final safeName = cleanName.isNotEmpty && cleanName.toLowerCase().endsWith('.py') ? cleanName : 'spider.py';
      final digest = sha256.convert(utf8.encode(raw)).toString().substring(0, 12);
      final cacheFile = sandboxRootOverride?.trim().isNotEmpty == true
          ? File(p.join(rootFallback, 'rules', 'PyHub', 'py', 'remote_${digest}_$safeName'))
          : (EngineFileSystemBridge.resolveHikerFile('hiker://files/rules/PyHub/py/remote_${digest}_$safeName') ??
              File(p.join(rootFallback, 'rules', 'PyHub', 'py', 'remote_${digest}_$safeName')));
      final hasCache = cacheFile.existsSync() && cacheFile.lengthSync() > 0;
      final isFresh = hasCache &&
          DateTime.now().difference(cacheFile.lastModifiedSync()) < const Duration(hours: 24);
      if (isFresh) {
        return (pyPath: cacheFile.path, error: null);
      }
      try {
        final resp = await dio.get<List<int>>(
          raw,
          cancelToken: cancelToken,
          options: Options(responseType: ResponseType.bytes, validateStatus: (s) => s != null && s >= 200 && s < 400),
        );
        final bytes = resp.data;
        if (bytes != null && bytes.isNotEmpty) {
          if (bytes.length > SubscriptionUrlClassifier.maxDownloadBytes) {
            return hasCache
                ? (pyPath: cacheFile.path, error: null)
                : (pyPath: null, error: '远端 Python 脚本超过 10MB 上限: $safeName');
          }
          final preview = utf8.decode(bytes.length > 512 ? bytes.sublist(0, 512) : bytes, allowMalformed: true);
          if (SubscriptionUrlClassifier.looksLikeHtmlErrorPage(preview)) {
            return hasCache
                ? (pyPath: cacheFile.path, error: null)
                : (pyPath: null, error: '远端 Python 脚本返回了 HTML 网页而非有效代码: $safeName');
          }
          await cacheFile.parent.create(recursive: true);
          final tmpFile = File('${cacheFile.path}.tmp');
          await tmpFile.writeAsBytes(bytes, flush: true);
          if (cacheFile.existsSync()) await cacheFile.delete();
          await tmpFile.rename(cacheFile.path);
          return (pyPath: cacheFile.path, error: null);
        }
        return hasCache
            ? (pyPath: cacheFile.path, error: null)
            : (pyPath: null, error: '远端 Python 脚本下载为空: $safeName');
      } catch (e) {
        if (hasCache) return (pyPath: cacheFile.path, error: null);
        return (pyPath: null, error: '远端 Python 脚本拉取失败 ($safeName): $e');
      }
    }

    final localPath = raw.split('?').first.trim();
    if (File(localPath).existsSync()) {
      return (pyPath: raw, error: null);
    }

    final baseName = p.basename(localPath).trim();
    if (baseName.isNotEmpty) {
      final sandboxCandidate = sandboxRootOverride?.trim().isNotEmpty == true
          ? File(p.join(rootFallback, 'rules', 'PyHub', 'py', baseName))
          : (EngineFileSystemBridge.resolveHikerFile('hiker://files/rules/PyHub/py/$baseName') ??
              File(p.join(rootFallback, 'rules', 'PyHub', 'py', baseName)));
      if (sandboxCandidate.existsSync()) {
        return (pyPath: sandboxCandidate.path, error: null);
      }
    }

    if (localPath.contains('/cache/file_picker/')) {
      return (
        pyPath: null,
        error: '未找到本地 Python 脚本 ($baseName)：单文件导入不会携带同级 .py 或临时缓存已失效，请改用「导入文件夹 / ZIP」一并导入',
      );
    }
    return (pyPath: null, error: '未找到 Python 脚本文件 ($baseName)，请确认文件存在或重新导入');
  }

  static Future<dynamic> handlePyStage(
    ToolkitResourceEntry entry, {
    required String stage,
    required String category,
    required String keyword,
    required int page,
    required String itemId,
    required String title,
    required String cover,
    required Dio dio,
    CancelToken? cancelToken,
    Map<String, dynamic> step = const {},
  }) async {
    final resolved = await resolveExecutablePyPath(entry, dio, cancelToken: cancelToken);
    if (resolved.pyPath == null) {
      final msg = resolved.error ?? 'Python 脚本不可用';
      if (stage == 'categories') return [const {'label': '推荐首页', 'value': ''}];
      if (stage == 'detail') return {'id': itemId, 'title': title, 'cover': cover, 'description': msg, 'playlists': const []};
      if (stage == 'play') return {'url': '', 'error': msg};
      return [
        {
          'id': '__py_err__',
          'title': msg,
          'badge': '脚本缺失',
          'cover': '',
          'sourceId': entry.id,
          'sourceType': entry.kind,
        }
      ];
    }
    final resolvedPyPath = resolved.pyPath!;
    final localEntry =
        await entryWithPlaybackCredentials(entry, stage, step, itemId);
    final effectiveExt = localEntry.ext;
    if (stage == 'categories') {
      final raw = await HikerPythonRunner.dispatch({
        'action': 'invoke',
        'pyPath': resolvedPyPath,
        'method': 'homeContent',
        'args': [true],
        'extend': effectiveExt,
      });
      final classes = TvBoxSpiderAdapter.normalizeHomeContent(raw)['class'] as List;
      return [
        const {'label': '推荐首页', 'value': ''},
        for (final c in classes.whereType<Map>())
          {'label': '${c['type_name'] ?? ''}', 'value': '${c['type_id'] ?? ''}'},
      ];
    }
    if (stage == 'list') {
      if (category.isNotEmpty) {
        final raw = await HikerPythonRunner.dispatch({
          'action': 'invoke',
          'pyPath': resolvedPyPath,
          'method': 'categoryContent',
          'args': [category, '$page', false, {}],
          'extend': effectiveExt,
        });
        return normalizeVodRecords(
          TvBoxSpiderAdapter.normalizeCategoryContent(raw)['list'] as List,
          entry.id,
          entry.kind,
          sourceUrl: resolvedPyPath,
        );
      }
      final raw = await HikerPythonRunner.dispatch({
        'action': 'invoke',
        'pyPath': resolvedPyPath,
        'method': 'homeContent',
        'args': [true],
        'extend': effectiveExt,
      });
      final hasErr = raw is Map && raw['__err'] != null;
      final norm = TvBoxSpiderAdapter.normalizeHomeContent(raw);
      var list = norm['list'] as List;
      if (!hasErr && list.isEmpty) {
        final hvRaw = await HikerPythonRunner.dispatch({
          'action': 'invoke',
          'pyPath': resolvedPyPath,
          'method': 'homeVideoContent',
          'args': const [],
          'extend': effectiveExt,
        });
        if (hvRaw is! Map || hvRaw['__err'] == null) {
          final hvList = TvBoxSpiderAdapter.normalizeHomeContent(hvRaw)['list'] as List;
          if (hvList.isNotEmpty) list = hvList;
        }
      }
      if (!hasErr && list.isEmpty) {
        final classes = norm['class'] as List;
        final firstTid = classes
            .whereType<Map>()
            .map((c) => '${c['type_id'] ?? ''}'.trim())
            .firstWhere((id) => id.isNotEmpty && id != 'error', orElse: () => '');
        if (firstTid.isNotEmpty) {
          final catRaw = await HikerPythonRunner.dispatch({
            'action': 'invoke',
            'pyPath': resolvedPyPath,
            'method': 'categoryContent',
            'args': [firstTid, '$page', false, {}],
            'extend': effectiveExt,
          });
          if (catRaw is! Map || catRaw['__err'] == null) {
            final catList = TvBoxSpiderAdapter.normalizeCategoryContent(catRaw)['list'] as List;
            if (catList.isNotEmpty) list = catList;
          }
        }
      }
      return normalizeVodRecords(list, entry.id, entry.kind, sourceUrl: resolvedPyPath);
    }
    if (stage == 'search') {
      final raw = await HikerPythonRunner.dispatch({
        'action': 'invoke',
        'pyPath': resolvedPyPath,
        'method': 'searchContent',
        'args': [keyword, false, '$page'],
        'extend': effectiveExt,
      });
      return normalizeVodRecords(
        TvBoxSpiderAdapter.normalizeSearchContent(raw)['list'] as List,
        entry.id,
        entry.kind,
        sourceUrl: resolvedPyPath,
      );
    }
    if (stage == 'detail') {
      final raw = await HikerPythonRunner.dispatch({
        'action': 'invoke',
        'pyPath': resolvedPyPath,
        'method': 'detailContent',
        'args': [
          [itemId]
        ],
        'extend': effectiveExt,
      });
      final list = TvBoxSpiderAdapter.normalizeDetailContent(raw)['list'] as List;
      if (list.isEmpty || list.first is! Map) {
        return {'id': itemId, 'title': title, 'cover': cover, 'playlists': const []};
      }
      return _buildVodDetail(
        Map<String, dynamic>.from(list.first as Map),
        fallbackId: itemId,
        fallbackTitle: title,
        fallbackCover: cover,
        sourceUrl: resolvedPyPath,
      );
    }
    if (stage == 'play') {
      final flag = '${step['flag'] ?? ''}'.trim();
      final playId = '${step['id'] ?? step['url'] ?? itemId}'.trim();
      if (playId.isEmpty) return const <String, dynamic>{};
      var raw = await HikerPythonRunner.dispatch({
        'action': 'invoke',
        'pyPath': resolvedPyPath,
        'method': 'playerContent',
        'args': [flag, playId, const []],
        'extend': effectiveExt,
      });
      final authProvider = NetdiskAccountStore.providerFromAuthDiagnostic(
          NeutralWorkerRuntimeBridge.diagnosticText(raw));
      if (authProvider != null) {
        final retryExt = await NetdiskAccountStore.buildMergedTvboxExtend(
          entry.ext,
          providerHint: '${entry.title} ${entry.baseUrl} $authProvider',
        );
        if (retryExt != effectiveExt) {
          raw = await HikerPythonRunner.dispatch({
            'action': 'invoke',
            'pyPath': resolvedPyPath,
            'method': 'playerContent',
            'args': [flag, playId, const []],
            'extend': retryExt,
          });
        }
      }
      final norm = TvBoxSpiderAdapter.normalizePlayerContent(raw);
      var url = NetdiskShareResolver.stripPushScheme('${norm['url'] ?? ''}');
      if (url.isEmpty) {
        url = NetdiskShareResolver.stripPushScheme('${step['url'] ?? playId}');
      }
      if (NetdiskShareResolver.detectProvider(url) != null) {
        return NetdiskShareResolver.resolveSharePlay(url, dio, cancelToken: cancelToken);
      }
      url = _appendInlineHeaders(url, '${norm['header'] ?? ''}'.trim());
      return {'url': url, 'parse': norm['parse'] ?? 0};
    }
    return const [];
  }

  static Future<dynamic> handleCmsStage(
    ToolkitResourceEntry entry, {
    required String stage,
    required String category,
    required String keyword,
    required int page,
    required String itemId,
    required String title,
    required String cover,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    final base = entry.baseUrl.trim();
    if (stage == 'categories') {
      final resp = await dio.get<dynamic>('$base?ac=list',
          cancelToken: cancelToken, options: Options(validateStatus: (_) => true));
      final map = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
      final cls = (map is Map && map['class'] is List) ? map['class'] as List : const [];
      return [
        const {'label': '全部频道', 'value': ''},
        for (final c in cls.whereType<Map>())
          {'label': '${c['type_name'] ?? ''}', 'value': '${c['type_id'] ?? ''}'},
      ];
    }
    if (stage == 'list' || stage == 'search') {
      final q = stage == 'search'
          ? {'ac': 'detail', 'wd': keyword, 'pg': page}
          : {'ac': 'detail', 'pg': page, if (category.isNotEmpty) 't': category};
      final resp = await dio.get<dynamic>(base,
          queryParameters: q,
          cancelToken: cancelToken,
          options: Options(validateStatus: (_) => true));
      final map = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
      final list = (map is Map && map['list'] is List) ? map['list'] as List : const [];
      return normalizeVodRecords(list, entry.id, entry.kind, sourceUrl: base);
    }
    if (stage == 'detail') {
      final resp = await dio.get<dynamic>(base,
          queryParameters: {'ac': 'detail', 'ids': itemId},
          cancelToken: cancelToken,
          options: Options(validateStatus: (_) => true));
      final map = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
      final list = (map is Map && map['list'] is List) ? map['list'] as List : const [];
      if (list.isEmpty || list.first is! Map) {
        return {'id': itemId, 'title': title, 'cover': cover, 'playlists': const []};
      }
      return _buildVodDetail(
        Map<String, dynamic>.from(list.first as Map),
        idOverride: itemId,
        fallbackId: itemId,
        fallbackTitle: title,
        fallbackCover: cover,
        sourceUrl: base,
      );
    }
    return const [];
  }

  static Map<String, dynamic> _buildVodDetail(
    Map<String, dynamic> vod, {
    String? idOverride,
    required String fallbackId,
    required String fallbackTitle,
    required String fallbackCover,
    required String sourceUrl,
  }) {
    final parsed = DslExpressionAndExtractors.runParsePlaylists(
      {'playFrom': vod['vod_play_from'] ?? '', 'playUrl': vod['vod_play_url'] ?? ''},
      const {
        'fromField': 'playFrom',
        'urlField': 'playUrl',
        'groupDelimiter': r'$$$',
        'episodeDelimiter': '#',
        'kvDelimiter': r'$',
      },
    );
    final ref = DslHikerCatalogNormalizer.deriveSourceReferer(sourceUrl);
    return {
      'id': idOverride ?? '${vod['vod_id'] ?? fallbackId}',
      'title': '${vod['vod_name'] ?? fallbackTitle}',
      'cover': DslHikerCatalogNormalizer.cleanCoverUrl(
          '${vod['vod_pic'] ?? fallbackCover}',
          baseUrl: sourceUrl),
      if (ref.isNotEmpty) 'referer': ref,
      'description': '${vod['vod_content'] ?? ''}',
      'playlists': parsed['playlists'] ?? const [],
    };
  }

  static String _appendInlineHeaders(String url, String headerRaw) {
    if (url.isEmpty || !headerRaw.startsWith('{')) return url;
    try {
      final hdrs = jsonDecode(headerRaw);
      if (hdrs is Map) {
        final suffix = StringBuffer();
        hdrs.forEach((k, v) {
          final ks = '$k'.trim();
          final vs = '$v'.trim();
          if (ks.isNotEmpty && vs.isNotEmpty && !url.contains('@$ks=')) {
            suffix.write('@$ks=$vs');
          }
        });
        return '$url$suffix';
      }
    } catch (_) {}
    return url;
  }

  static List<Map<String, dynamic>> normalizeVodRecords(
    List list,
    String sourceId,
    String sourceType, {
    String? sourceUrl,
  }) {
    final fallbackReferer = DslHikerCatalogNormalizer.deriveSourceReferer(sourceUrl);
    return list
        .whereType<Map>()
        .map((it) {
          final actor = '${it['vod_actor'] ?? ''}'.trim();
          final remarks = '${it['vod_remarks'] ?? it['badge'] ?? ''}'.trim();
          final sub = actor.isNotEmpty
              ? actor
              : (it['vod_id'] == 'err_notice' ? remarks : '');
          final rawPic = '${it['vod_pic'] ?? it['cover'] ?? ''}'.trim();
          final cleanPic = DslHikerCatalogNormalizer.cleanCoverUrl(rawPic, baseUrl: sourceUrl);
          final itemRef = '${it['referer'] ?? ''}'.trim();
          final effectiveRef = itemRef.isNotEmpty ? itemRef : fallbackReferer;
          return {
            'id': '${it['vod_id'] ?? it['id'] ?? ''}',
            'title': '${it['vod_name'] ?? it['title'] ?? ''}'.trim(),
            'cover': cleanPic,
            'banner': cleanPic,
            if (effectiveRef.isNotEmpty) 'referer': effectiveRef,
            'badge': remarks,
            'subtitle': sub,
            'url': '${it['vod_id'] ?? it['id'] ?? ''}',
            'sourceId': sourceId,
            'sourceType': sourceType,
          };
        })
        .where((m) => (m['title'] as String).isNotEmpty)
        .toList();
  }

  static Future<ToolkitResourceEntry> entryWithPlaybackCredentials(
    ToolkitResourceEntry entry,
    String stage,
    Map<String, dynamic> step,
    String itemId, {
    String providerOverride = '',
  }) async {
    if (stage != 'play') return entry;
    final playReference = '${step['id'] ?? step['url'] ?? itemId}'.trim();
    final detectedProvider =
        playReference.isEmpty ? null : NetdiskShareResolver.detectProvider(playReference);
    final provider =
        providerOverride.trim().isNotEmpty ? providerOverride.trim() : detectedProvider;
    final ext = await NetdiskAccountStore.buildMergedTvboxExtend(
      entry.ext,
      providerHint: '${entry.title} ${entry.baseUrl} ${provider ?? ''}',
    );
    return entry.copyWith(ext: ext);
  }
}
