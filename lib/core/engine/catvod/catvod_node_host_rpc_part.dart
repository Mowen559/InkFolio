part of 'catvod_node_host_client.dart';

extension CatVodNodeHostRpcExt on CatVodNodeHostClient {
  /// 中立透明 HTTP/JSON RPC 调用，直接向已加载的 Worker 环回端口转发路径与载荷
  Future<dynamic> callRpc(
    String sourceId,
    String dirPath, {
    required String path,
    String method = 'POST',
    dynamic body,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    final loaded = await loadSource(sourceId, dirPath, dio);
    if (loaded.port == null) {
      debugPrint('[CatVodNodeHost] callRpc loadSource failed ($dirPath, $path): ${loaded.error}');
      return {
        '__err': loaded.error ?? 'Node Worker 加载失败',
        if (useIosJscHost && CatVodIosJscRunner.instance.lastLoadRequiresLanRelay(dirPath)) '__requiresLanRelay': true,
      };
    }
    final cleanPath = path.startsWith('/') ? path : '/$path';
    final url = 'http://127.0.0.1:${loaded.port}$cleanPath';
    final resp = await dio.request<dynamic>(
      url,
      data: body,
      cancelToken: cancelToken,
      options: Options(
        method: method.toUpperCase(),
        validateStatus: (_) => true,
        receiveTimeout: const Duration(seconds: 12),
      ),
    );
    final parsed = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
    if ((resp.statusCode ?? 200) == 404 && parsed is Map && parsed['statusCode'] == null) {
      return {...parsed, 'statusCode': 404};
    }
    return parsed;
  }

  /// 调用 CatVod HTTP Worker 标准路由（兼容 OpenVod / CatVod HTTP POST/GET 契约）
  Future<dynamic> callStage(
    String sourceId,
    String dirPath, {
    required String stage,
    String category = '',
    String keyword = '',
    int page = 1,
    String id = '',
    String flag = '',
    Map<String, dynamic> filters = const {},
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    final loaded = await loadSource(sourceId, dirPath, dio);
    if (loaded.port == null) {
      return {
        '__err': loaded.error ?? 'CatVod 加载失败',
        if (useIosJscHost && CatVodIosJscRunner.instance.lastLoadRequiresLanRelay(dirPath)) '__requiresLanRelay': true,
      };
    }
    final base = 'http://127.0.0.1:${loaded.port}';
    Future<dynamic> req(String path, Map<String, dynamic> body) async {
      final resp = await dio.post<dynamic>(
        '$base$path',
        data: body,
        cancelToken: cancelToken,
        options: Options(validateStatus: (_) => true, receiveTimeout: const Duration(seconds: 12)),
      );
      return resp.data is String ? jsonDecode(resp.data as String) : resp.data;
    }

    switch (stage) {
      case 'categories':
      case 'home':
        return req('/home', const {});
      case 'list':
        if (category.isEmpty) return req('/home', const {});
        return req('/category', {'id': category, 'page': page, 'filter': filters.isNotEmpty, 'filters': filters});
      case 'search':
        return req('/search', {'wd': keyword, 'page': page});
      case 'detail':
        return req('/detail', {'id': id});
      case 'play':
        return req('/play', {'flag': flag, 'id': id, 'flags': const []});
      default:
        return const {};
    }
  }

  Future<Map<String, dynamic>> probeSource(String sourceId, String dirPath, Dio dio) async {
    final sw = Stopwatch()..start();
    final res = await callStage(sourceId, dirPath, stage: 'home', dio: dio);
    sw.stop();
    if (res is Map && res['__err'] != null) {
      return {
        'ok': false,
        'note': '${res['__err']}',
        if (res['__requiresLanRelay'] == true) 'requiresLanRelay': true,
        'ms': sw.elapsedMilliseconds,
      };
    }
    if (res is Map) {
      final cls = (res['class'] is List) ? (res['class'] as List).length : 0;
      final list = (res['list'] is List) ? (res['list'] as List).length : 0;
      final suffix = useIosJscHost ? ' · iOS JSC 兼容' : '';
      return {'ok': cls > 0 || list > 0, 'note': '$cls 分类 · $list 条目$suffix', 'ms': sw.elapsedMilliseconds};
    }
    return {'ok': false, 'note': '无响应数据', 'ms': sw.elapsedMilliseconds};
  }

  Future<void> _unloadWorker(String dirKey, Dio dio) async {
    _loadedPorts.remove(dirKey);
    final ctrlPort = _controlPort;
    final tok = _token;
    if (ctrlPort == null || tok == null) return;
    try {
      await dio.post<dynamic>(
        'http://127.0.0.1:$ctrlPort/unload',
        data: {'id': dirKey},
        options: Options(headers: {'x-token': tok}, receiveTimeout: const Duration(seconds: 3), validateStatus: (_) => true),
      );
    } catch (_) {}
  }

  void _teardown() {
    _loadedPorts.clear();
    _lastCredDigestByDir.clear();
    _proc = null;
    _controlPort = null;
    _msgPort = null;
    _token = null;
    final srv = _msgServer;
    _msgServer = null;
    if (srv != null) unawaited(srv.close(force: true));
  }

  Future<void> dispose() async {
    await CatVodIosJscRunner.instance.dispose();
    if (_isAndroidNativeHost) {
      // nodejs-mobile 单进程内仅允许初始化一次 node_start，回收时仅卸载各猫源 worker 并保留控制端口复用
      final dirs = _loadedPorts.keys.toList();
      if (dirs.isNotEmpty) {
        final dio = Dio();
        for (final dirKey in dirs) { await _unloadWorker(dirKey, dio); }
        dio.close(force: true);
      }
      _loadedPorts.clear();
      _lastCredDigestByDir.clear();
      return;
    }
    final p = _proc;
    _teardown();
    if (p == null) return;
    try { await p.stdin.close(); } catch (_) {}
    try { p.kill(); await p.exitCode.timeout(const Duration(seconds: 2), onTimeout: () => -1); } catch (_) {}
  }
}
