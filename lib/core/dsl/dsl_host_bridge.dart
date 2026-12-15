import 'dsl_capability_policy.dart';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../agent/host_capability_catalog.dart';
import '../toolkits/dsl_app_capability_binding_store.dart';
import '../toolkits/dsl_detail_enrichment_service.dart';
import '../toolkits/dsl_resource_pack_sync_service.dart';
import '../toolkits/dsl_resource_source_store.dart';
import '../toolkits/dsl_source_projection_service.dart';
import '../toolkits/dsl_toolkit_catalog_router.dart';
import '../toolkits/dsl_toolkit_host_actions.dart';
import '../toolkits/local_credential_vault_service.dart';
import '../toolkits/netdisk_account_store.dart';
import '../toolkits/neutral_js_eval_bridge.dart';
import '../toolkits/neutral_lan_rpc_bridge.dart';
import '../toolkits/neutral_sandbox_file_bridge.dart';
import '../toolkits/neutral_worker_runtime_bridge.dart';
import '../toolkits/series_tracker_service.dart';
import '../toolkits/toolkit_models.dart';
import '../../domain/models/rule_item.dart';
import '../../presentation/pages/detail_page.dart';
import '../../presentation/pages/market_page.dart';
import '../../presentation/pages/rules/rule_import_dialog.dart';
import '../../presentation/pages/sync/appearance_settings_sheet.dart';
import '../database/app_database.dart';
import '../together/together_dsl_bridge.dart';
import 'dsl_history_favorite_bridge.dart';
import 'dsl_media_catalog_bridge.dart';
import 'dsl_role_dispatcher.dart';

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
    String? appName,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    await DslCapabilityPolicy.requireStep({...step, 'op': 'hostQuery'});
    final target = step['target']?.toString() ?? '';
    switch (target) {
      case 'appPrefs':
        return loadAppPrefs(appId);
      case 'favorites':
        return DslHistoryFavoriteBridge.executeFavoritesQuery(appId, step, appName: appName);
      case 'history':
        return DslHistoryFavoriteBridge.executeHistoryQuery(appId, step, appName: appName);
      case 'tracking':
        return (await SeriesTrackerService.loadTracked()).map((e) => e.toCardMap()).toList();
      case 'installedRules':
        return _loadInstalledSources(
          appId,
          activeSourceId: '${step['activeSourceId'] ?? ''}'.trim(),
        );
      case 'mediaCatalog':
        if (step['stage'] == 'detail' && step['unifyPlaylists'] == true) {
          await NetdiskAccountStore.ensureLoaded();
        }
        final catalogRes = await DslMediaCatalogBridge.queryCatalog(step, hostAppId: appId, dio: dio, cancelToken: cancelToken);
        if (step['stage'] == 'detail' && step['unifyPlaylists'] == true && catalogRes is Map) {
          return DslDetailEnrichmentService.convergeDetailPlaylists(Map<String, dynamic>.from(catalogRes));
        }
        return catalogRes;
      case 'toolkit':
        return DslToolkitCatalogRouter.queryToolkit(step, dio, cancelToken: cancelToken);
      case 'localVault':
        return LocalCredentialVaultService.handleHostQuery(step);
      case 'nodeWorker':
        return NeutralWorkerRuntimeBridge.executeNodeWorker(step, dio, cancelToken: cancelToken);
      case 'pythonSpider':
        return NeutralWorkerRuntimeBridge.executePythonSpider(step);
      case 'androidJarBridge':
      case 'bytecodeReflect':
        return NeutralWorkerRuntimeBridge.executeAndroidJarBridge(step, dio: dio);
      case 'jsEval':
        return NeutralJsEvalBridge.execute(step, dio);
      case 'lanRpc':
        return NeutralLanRpcBridge.execute(step, dio, cancelToken: cancelToken);
      case 'resourceStore':
        return _executeResourceStoreQuery(step, ctx: ctx, appId: appId);
      case 'sandboxFile':
        return NeutralSandboxFileBridge.execute(step, dio);
      case 'listProviders':
        return DslRoleDispatcher.listProvidersForHost(step);
      case 'capabilityStatus':
        return DslAppCapabilityBindingStore.computeCapabilityStatus(appId);
      case 'hostCapabilities':
        return HostCapabilityCatalog.query(
          category: '${step['category'] ?? 'all'}',
          query: '${step['query'] ?? ''}',
        );
      case 'static':
        final raw = step['value'] ?? step['fallback'] ?? const [];
        final key = '${step['keyParam'] ?? ''}'.trim();
        if (key.isNotEmpty && raw is Map) {
          return raw[key] ?? step['fallback'];
        }
        return raw;
      case 'probeUrl':
        return _probeSources(step['urls'], dio, cancelToken: cancelToken);
      case 'togetherRoom':
        return TogetherDslBridge.executeHostQuery(step);
      default:
        return step['fallback'] ?? const [];
    }
  }

  static Future<dynamic> _executeResourceStoreQuery(
    Map<String, dynamic> step, {
    Map<String, dynamic> ctx = const {},
    String appId = '',
  }) async {
    final action = '${step['action'] ?? 'list'}'.trim();
    if (action == 'upsertBatch') {
      final rawItems = step['items'] is List ? step['items'] as List : const [];
      final entries = <ToolkitResourceEntry>[];
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        final entry = ToolkitResourceEntry.fromJson(Map<String, dynamic>.from(raw));
        if (entry.id.isNotEmpty && entry.title.isNotEmpty) {
          entries.add(entry);
        }
      }
      final params = ctx['params'] is Map
          ? Map<String, dynamic>.from(ctx['params'] as Map)
          : const <String, dynamic>{};
      final savedEntries = await DslResourcePackSyncService.recordBatchImport(
        appId: appId,
        entries: entries,
        params: params,
      );
      final saved = savedEntries.map((e) => e.toJson()).toList();
      return {'imported': saved.length, 'items': saved, 'mode': 'single_repo'};
    }
    if (action == 'find') {
      final entry = await DslResourceSourceStore.findById('${step['id'] ?? ''}'.trim());
      return entry?.toJson();
    }
    final all = await DslResourceSourceStore.loadAll();
    return all.map((e) => e.toJson()).toList();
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
        final probed = await NeutralWorkerRuntimeBridge.executeNodeWorker(
          {'action': 'probe', 'sourceId': '${src['id'] ?? 'cat'}', 'dirPath': url},
          dio,
          cancelToken: cancelToken,
        );
        final ok = probed is Map && probed['ok'] == true;
        final note = '${probed is Map ? (probed['note'] ?? (ok ? '可用' : '加载失败')) : '加载失败'}';
        return {...src, 'statusText': ok ? '${probed['ms']}ms · $note' : note};
      }
      if (kind == 'tvbox_py' || url.toLowerCase().endsWith('.py')) {
        final sw = Stopwatch()..start();
        try {
          final probed = await NeutralWorkerRuntimeBridge.executePythonSpider({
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
      final k = '${f['field'] ?? f['key'] ?? ''}';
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
                        controller: controllers['${fields[i]['field'] ?? fields[i]['key'] ?? ''}'],
                        decoration: InputDecoration(
                          labelText: '${fields[i]['label'] ?? fields[i]['field'] ?? fields[i]['key'] ?? ''}',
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
    Future<void>.delayed(const Duration(milliseconds: 350), () {
      for (final c in controllers.values) {
        c.dispose();
      }
    });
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
      case 'market':
        final cat = '${params?['category'] ?? ''}'.trim();
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => MarketPage(initialCategory: cat.isEmpty ? null : cat)),
        );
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
      case 'downloads':
        await Navigator.of(context).pushNamed('/downloads');
        return true;
      case 'batchDownload':
        DslDetailEnrichmentService.openBatchDownloadSheet(context, params ?? const {});
        return true;
      case 'hostSettings':
        await AppearanceSettingsSheet.show(context);
        return true;
      case 'desktop':
        Navigator.of(context).popUntil((r) => r.isFirst);
        return true;
      case 'pinToDesktop':
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('已将当前微应用同步至规则列表，可在首页或规则管理快速打开')),
          );
        }
        return true;
    }
    return false;
  }
}
