import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../engine/catvod/catvod_node_host_client.dart';
import '../engine/python/hiker_python_runner.dart';
import '../toolkits/dsl_source_projection_service.dart';
import '../toolkits/dsl_toolkit_catalog_router.dart';
import '../toolkits/dsl_toolkit_host_actions.dart';
import '../toolkits/series_tracker_service.dart';
import '../../domain/models/rule_item.dart';
import '../../presentation/pages/detail_page.dart';
import '../../presentation/pages/rules/rule_import_dialog.dart';
import '../../presentation/pages/sync/appearance_settings_sheet.dart';
import '../database/app_database.dart';
import 'dsl_media_catalog_bridge.dart';

/// DeepPage DSL 宿主只读数据查询、应用级隔离偏好、内嵌模态表单与受控宿主导航桥接
class DslHostBridge {
  static String prefStorageKey(String appId) => 'dsl_app_pref:$appId';

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(String appId)? debugLoadAppPrefsOverride;

  static Future<Map<String, dynamic>> loadAppPrefs(String appId) async {
    final override = debugLoadAppPrefsOverride;
    if (override != null) return override(appId);
    try {
      final raw = await AppDatabase.instance.getVar(prefStorageKey(appId));
      if (raw == null || raw.trim().isEmpty) return <String, dynamic>{};
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  static Future<Map<String, dynamic>> saveAppPref(String appId, String key, dynamic value) async {
    if (key.trim().isEmpty) return loadAppPrefs(appId);
    return saveAppPrefs(appId, {key: value});
  }

  static Future<Map<String, dynamic>> saveAppPrefs(String appId, Map<String, dynamic> patch) async {
    final prefs = await loadAppPrefs(appId);
    for (final entry in patch.entries) {
      if (entry.key.trim().isNotEmpty) prefs[entry.key] = entry.value;
    }
    await AppDatabase.instance.putVar(prefStorageKey(appId), jsonEncode(prefs));
    return prefs;
  }

  static Future<dynamic> executeHostQuery(
    Map<String, dynamic> step,
    Map<String, dynamic> ctx, {
    required String appId,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    final target = step['target']?.toString() ?? '';
    switch (target) {
      case 'appPrefs':
        return loadAppPrefs(appId);
      case 'favorites':
        return _loadFavorites();
      case 'history':
        return _loadHistory();
      case 'tracking':
        return (await SeriesTrackerService.loadTracked()).map((e) => e.toCardMap()).toList();
      case 'installedRules':
        return _loadInstalledSources(
          appId,
          activeSourceId: '${step['activeSourceId'] ?? ''}'.trim(),
        );
      case 'mediaCatalog':
        return DslMediaCatalogBridge.queryCatalog(step, hostAppId: appId, dio: dio, cancelToken: cancelToken);
      case 'toolkit':
        return DslToolkitCatalogRouter.queryToolkit(step, dio, cancelToken: cancelToken);
      case 'probeUrl':
        return _probeSources(step['urls'], dio, cancelToken: cancelToken);
      default:
        return step['fallback'] ?? const [];
    }
  }

  static Future<List<Map<String, dynamic>>> _loadFavorites() async {
    try {
      final rows = await AppDatabase.instance.getAllFavorites();
      return rows.map((r) {
        final ruleTitle = '${r['rule_title'] ?? ''}'.trim();
        return <String, dynamic>{
          'id': '${r['id'] ?? ''}',
          'title': '${r['title'] ?? '未命名'}',
          'cover': '${r['pic_url'] ?? ''}',
          'badge': ruleTitle.isNotEmpty ? ruleTitle : '收藏',
          'subtitle': ruleTitle,
          'url': '${r['detail_url'] ?? ''}',
        };
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<List<Map<String, dynamic>>> _loadHistory() async {
    try {
      final rows = await AppDatabase.instance.getHistoryList(limit: 40);
      return rows.map((r) {
        final ep = '${r['episode_title'] ?? ''}'.trim();
        final ruleTitle = '${r['rule_title'] ?? ''}'.trim();
        return <String, dynamic>{
          'id': '${r['detail_url'] ?? r['id'] ?? ''}',
          'title': '${r['series_title'] ?? '未命名'}',
          'cover': '${r['pic_url'] ?? ''}',
          'badge': ep.isNotEmpty ? ep : ruleTitle,
          'subtitle': ruleTitle,
          'url': '${r['video_url'] ?? r['detail_url'] ?? ''}',
        };
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<List<Map<String, dynamic>>> _loadInstalledSources(
    String appId, {
    String activeSourceId = '',
  }) =>
      DslSourceProjectionService.loadProjectedSources(
        appId,
        activeSourceId: activeSourceId,
      );

  static Future<List<Map<String, dynamic>>> _probeSources(
    dynamic rawSources,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    final list = rawSources is List ? rawSources.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : <Map<String, dynamic>>[];
    if (list.isEmpty) return const [];
    return Future.wait(list.map((src) async {
      final url = '${src['url'] ?? ''}'.trim();
      final kind = '${src['kind'] ?? ''}'.trim().toLowerCase();
      if (kind == 'tvbox_jar') {
        return {...src, 'statusText': '仅 Android 支持 Jar'};
      }
      if (kind == 'tvbox_cat') {
        final probed = await CatVodNodeHostClient.instance.probeSource('${src['id'] ?? 'cat'}', url, dio);
        final ok = probed['ok'] == true;
        final note = '${probed['note'] ?? (ok ? '可用' : '加载失败')}';
        return {...src, 'statusText': ok ? '${probed['ms']}ms · $note' : note};
      }
      if (kind == 'tvbox_py' || url.toLowerCase().endsWith('.py')) {
        final sw = Stopwatch()..start();
        try {
          final probed = await HikerPythonRunner.dispatch({
            'action': 'probe',
            'pyPath': url,
            'extend': '${src['ext'] ?? ''}',
          });
          sw.stop();
          if (probed is Map) {
            final ok = probed['ok'] == true;
            final note = '${probed['note'] ?? (ok ? '可用' : '执行失败')}';
            final ms = probed['ms'] ?? sw.elapsedMilliseconds;
            return {...src, 'statusText': ok ? '${ms}ms · $note' : note};
          }
        } catch (e) {
          sw.stop();
          return {...src, 'statusText': '探测异常: $e'};
        }
      }
      if (!url.startsWith('http://') && !url.startsWith('https://')) {
        return {...src, 'statusText': '未配置网络地址'};
      }
      final sw = Stopwatch()..start();
      try {
        final resp = await dio.get<String>(
          url,
          cancelToken: cancelToken,
          options: Options(sendTimeout: const Duration(seconds: 4), receiveTimeout: const Duration(seconds: 4), validateStatus: (_) => true),
        );
        sw.stop();
        final ok = (resp.statusCode ?? 0) >= 200 && (resp.statusCode ?? 0) < 400;
        return {...src, 'statusText': ok ? '${sw.elapsedMilliseconds}ms 可用' : 'HTTP ${resp.statusCode}'};
      } catch (_) {
        sw.stop();
        return {...src, 'statusText': '连接超时'};
      }
    }));
  }

  static Future<Map<String, dynamic>?> showDslModal(BuildContext context, Map<String, dynamic> act) async {
    final title = '${act['title'] ?? '操作'}';
    final message = '${act['message'] ?? ''}'.trim();
    final submitLabel = '${act['submitLabel'] ?? '确定'}';
    final fields = act['fields'] is List ? (act['fields'] as List).whereType<Map>().toList() : const <Map>[];
    final controllers = <String, TextEditingController>{};
    for (final f in fields) {
      final k = '${f['field'] ?? ''}';
      if (k.isNotEmpty) controllers[k] = TextEditingController(text: '${f['defaultValue'] ?? ''}');
    }

    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => FocusScope(
        autofocus: true,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (message.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(message, style: const TextStyle(fontSize: 13.5))),
                  for (var i = 0; i < fields.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextField(
                        autofocus: i == 0,
                        textInputAction: i + 1 < fields.length ? TextInputAction.next : TextInputAction.done,
                        controller: controllers['${fields[i]['field'] ?? ''}'],
                        decoration: InputDecoration(
                          labelText: '${fields[i]['label'] ?? fields[i]['field'] ?? ''}',
                          hintText: '${fields[i]['placeholder'] ?? ''}',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          isDense: true,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
            FilledButton(
              autofocus: fields.isEmpty,
              onPressed: () {
                final values = <String, dynamic>{};
                for (final entry in controllers.entries) {
                  values[entry.key] = entry.value.text.trim();
                }
                Navigator.of(ctx).pop(values);
              },
              child: Text(submitLabel),
            ),
          ],
        ),
      ),
    );
    for (final c in controllers.values) {
      c.dispose();
    }
    return result;
  }

  static Future<bool> handleOpenHost(
    BuildContext context,
    String target, {
    Map<String, dynamic>? params,
    VoidCallback? onOpenRuleDrawer,
  }) async {
    if (!context.mounted) return false;
    if (target.startsWith('toolkit')) {
      return DslToolkitHostActions.handleTarget(context, target, params: params);
    }
    switch (target) {
      case 'hikerDetail':
        final srcId = '${params?['sourceId'] ?? ''}'.trim();
        final detailUrl = '${params?['detailUrl'] ?? ''}'.trim();
        if (srcId.isEmpty || detailUrl.isEmpty) return false;
        final rules = await AppDatabase.instance.getAllRules();
        final matched = rules.where((r) => r.id == srcId || r.title == srcId).toList();
        if (matched.isNotEmpty && context.mounted) {
          final rule = matched.first;
          final item = RuleItem(
            title: '${params?['title'] ?? rule.title}',
            img: '${params?['cover'] ?? ''}',
            url: detailUrl,
          );
          await Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => DetailPage(rule: rule, item: item, targetUrl: detailUrl.split(';').first)),
          );
          return true;
        }
        return false;
      case 'ruleDrawer':
        onOpenRuleDrawer?.call();
        return true;
      case 'importDialog':
        RuleImportDialog.showImportDialog(context: context, onReloadRules: () async {});
        return true;
      case 'ruleManager':
        await Navigator.of(context).pushNamed('/rules_manager');
        return true;
      case 'search':
        await Navigator.of(context).pushNamed('/search');
        return true;
      case 'favorites':
        await Navigator.of(context).pushNamed('/favorites_history');
        return true;
      case 'sync':
        await Navigator.of(context).pushNamed('/sync');
        return true;
      case 'hostSettings':
        await AppearanceSettingsSheet.show(context);
        return true;
    }
    return false;
  }
}
