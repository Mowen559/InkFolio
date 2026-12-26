import 'dsl_capability_policy.dart';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../agent/host_capability_catalog.dart';
import '../bootstrap/data_bootstrap_coordinator.dart';
import '../browser/browser_dsl_store.dart';
import '../toolkits/dsl_app_capability_binding_store.dart';
import '../toolkits/dsl_detail_enrichment_service.dart';
import '../toolkits/dsl_resource_pack_sync_service.dart';
import '../toolkits/dsl_resource_source_store.dart';
import '../toolkits/dsl_source_projection_service.dart';
import '../toolkits/dsl_toolkit_catalog_router.dart';
import '../toolkits/local_credential_vault_service.dart';
import '../toolkits/netdisk_account_store.dart';
import '../toolkits/neutral_js_eval_bridge.dart';
import '../toolkits/neutral_lan_rpc_bridge.dart';
import '../toolkits/neutral_sandbox_file_bridge.dart';
import '../toolkits/neutral_worker_runtime_bridge.dart';
import '../toolkits/series_tracker_service.dart';
import '../toolkits/toolkit_models.dart';
import '../../presentation/dsl/dsl_form_widgets.dart'
    show parseDslBoolValue, parseDslSelectOptions;
import '../database/app_database.dart';
import '../together/together_dsl_bridge.dart';
import 'dsl_history_favorite_bridge.dart';
import 'dsl_host_navigation_helper.dart';
import 'dsl_media_catalog_bridge.dart';
import 'dsl_role_dispatcher.dart';

/// DeepPage DSL 宿主只读数据查询、应用级隔离偏好、内嵌模态表单与受控宿主导航桥接
class DslHostBridge {
  static String prefStorageKey(String appId) => 'dsl_app_pref:$appId';

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(String appId)?
      debugLoadAppPrefsOverride;

  static final Map<String, Map<String, dynamic>> _prefsCache = {};
  static int _prefsDbEpoch = -1;
  static int _prefsKvEpoch = -1;

  static void _syncPrefsCacheEpoch() {
    final de = AppDatabase.dbInstanceEpoch;
    final ke = AppDatabase.kvMutationEpoch;
    if (_prefsDbEpoch != de || _prefsKvEpoch != ke) {
      _prefsCache.clear();
      _prefsDbEpoch = de;
      _prefsKvEpoch = ke;
    }
  }

  static Future<Map<String, dynamic>> loadAppPrefs(String appId) async {
    final override = debugLoadAppPrefsOverride;
    if (override != null) return override(appId);
    _syncPrefsCacheEpoch();
    final cached = _prefsCache[appId];
    if (cached != null) return Map<String, dynamic>.from(cached);
    try {
      final raw = await AppDatabase.instance.getVar(prefStorageKey(appId));
      final parsed = (raw != null && raw.trim().isNotEmpty) ? jsonDecode(raw) : null;
      final out = parsed is Map ? Map<String, dynamic>.from(parsed) : <String, dynamic>{};
      return _prefsCache[appId] = Map<String, dynamic>.from(out);
    } catch (_) { return <String, dynamic>{}; }
  }

  static Future<Map<String, dynamic>> saveAppPref(String appId, String key, dynamic value) async =>
      key.trim().isEmpty ? loadAppPrefs(appId) : saveAppPrefs(appId, {key: value});

  static Future<Map<String, dynamic>> saveAppPrefs(
      String appId, Map<String, dynamic> patch) async {
    final prefs = await loadAppPrefs(appId);
    for (final entry in patch.entries) {
      if (entry.key.trim().isNotEmpty) prefs[entry.key] = entry.value;
    }
    await AppDatabase.instance.putVar(prefStorageKey(appId), jsonEncode(prefs));
    _syncPrefsCacheEpoch();
    _prefsCache[appId] = Map<String, dynamic>.from(prefs);
    return prefs;
  }

  static Future<dynamic> executeHostQuery(
    Map<String, dynamic> step,
    Map<String, dynamic> ctx, {
    required String appId,
    String? appName,
    required Dio dio,
    CancelToken? cancelToken,
    void Function(dynamic)? onPartialData,
  }) async {
    await DslCapabilityPolicy.requireStep({...step, 'op': 'hostQuery'});
    final target = step['target']?.toString() ?? '';
    switch (target) {
      case 'appPrefs': return loadAppPrefs(appId);
      case 'favorites': return DslHistoryFavoriteBridge.executeFavoritesQuery(appId, step, appName: appName);
      case 'history': return DslHistoryFavoriteBridge.executeHistoryQuery(appId, step, appName: appName);
      case 'tracking': return (await SeriesTrackerService.loadTracked()).map((e) => e.toCardMap()).toList();
      case 'installedRules': return _loadInstalledSources(appId, activeSourceId: '${step['activeSourceId'] ?? ''}'.trim());
      case 'mediaCatalog':
        if (step['stage'] == 'detail' && step['unifyPlaylists'] == true) await NetdiskAccountStore.ensureLoaded();
        final catalogRes = await DslMediaCatalogBridge.queryCatalog(step, hostAppId: appId, dio: dio, cancelToken: cancelToken, onPartialData: onPartialData);
        if (step['stage'] == 'detail' && step['unifyPlaylists'] == true && catalogRes is Map) {
          return DslDetailEnrichmentService.convergeDetailPlaylists(Map<String, dynamic>.from(catalogRes));
        }
        return catalogRes;
      case 'toolkit': return DslToolkitCatalogRouter.queryToolkit(step, dio, appId: appId, cancelToken: cancelToken);
      case 'localVault': return LocalCredentialVaultService.handleHostQuery(step);
      case 'nodeWorker': return NeutralWorkerRuntimeBridge.executeNodeWorker(step, dio, cancelToken: cancelToken);
      case 'pythonSpider': return NeutralWorkerRuntimeBridge.executePythonSpider(step);
      case 'androidJarBridge':
      case 'bytecodeReflect': return NeutralWorkerRuntimeBridge.executeAndroidJarBridge(step, dio: dio, cancelToken: cancelToken);
      case 'jsEval': return NeutralJsEvalBridge.execute(step, dio);
      case 'lanRpc': return NeutralLanRpcBridge.execute(step, dio, cancelToken: cancelToken);
      case 'resourceStore': return _executeResourceStoreQuery(step, ctx: ctx, appId: appId);
      case 'sandboxFile': return NeutralSandboxFileBridge.execute(step, dio);
      case 'listProviders': return DslRoleDispatcher.listProvidersForHost(step);
      case 'capabilityStatus': return DslAppCapabilityBindingStore.computeCapabilityStatus(appId);
      case 'hostCapabilities': return HostCapabilityCatalog.query(category: '${step['category'] ?? 'all'}', query: '${step['query'] ?? ''}');
      case 'static':
        final raw = step['value'] ?? step['fallback'] ?? const [];
        final key = '${step['keyParam'] ?? ''}'.trim();
        return (key.isNotEmpty && raw is Map) ? (raw[key] ?? step['fallback']) : raw;
      case 'probeUrl': return _probeSources(step['urls'], dio, cancelToken: cancelToken);
      case 'browserBookmarks':
        final bms = await BrowserDslStore.instance.getBookmarks(groupId: step['groupId']?.toString());
        return bms.isEmpty && step['fallback'] is List ? step['fallback'] : bms.map((b) => b.toMap()).toList();
      case 'browserGroups':
        final groups = await BrowserDslStore.instance.getGroups();
        return groups.isEmpty && step['fallback'] is List ? step['fallback'] : groups.map((g) => g.toMap()).toList();
      case 'browserHistory': return (await BrowserDslStore.instance.getHistory()).map((h) => h.toMap()).toList();
      case 'browserDomainConfig':
        final cfg = await BrowserDslStore.instance.getDomainConfig('${step['host'] ?? ''}');
        return cfg?.toMap() ?? step['fallback'] ?? const <String, dynamic>{};
      case 'bookmarkSearch': return BrowserDslStore.expandBookmarkSearch('${step['query'] ?? ''}', await BrowserDslStore.instance.getBookmarks());
      case 'togetherRoom': return TogetherDslBridge.executeHostQuery(step);
      case 'bootstrap':
        await DataBootstrapCoordinator.instance.ensureLoaded();
        final st = DataBootstrapCoordinator.instance.state;
        return {
          'completedCount': st.completedCount,
          'totalCount': st.totalCount,
          'failedCount': st.failedCount,
          'hasResumable': st.hasResumableWork,
          'isRunning': DataBootstrapCoordinator.instance.isRunning,
        };
      default: return step['fallback'] ?? const [];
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
        final entry =
            ToolkitResourceEntry.fromJson(Map<String, dynamic>.from(raw));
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
      final entry =
          await DslResourceSourceStore.findById('${step['id'] ?? ''}'.trim());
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
    final list = rawSources is List
        ? rawSources
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : <Map<String, dynamic>>[];
    if (list.isEmpty) return const [];
    return Future.wait(list.map((src) async {
      final url = '${src['url'] ?? ''}'.trim();
      final kind = '${src['kind'] ?? ''}'.trim().toLowerCase();
      if (kind == 'tvbox_jar') {
        return {...src, 'statusText': '仅 Android 支持 Jar'};
      }
      if (kind == 'tvbox_cat') {
        final probed = await NeutralWorkerRuntimeBridge.executeNodeWorker(
          {
            'action': 'probe',
            'sourceId': '${src['id'] ?? 'cat'}',
            'dirPath': url
          },
          dio,
          cancelToken: cancelToken,
        );
        final ok = probed is Map && probed['ok'] == true;
        final note =
            '${probed is Map ? (probed['note'] ?? (ok ? '可用' : '加载失败')) : '加载失败'}';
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
          options: Options(
              sendTimeout: const Duration(seconds: 4),
              receiveTimeout: const Duration(seconds: 4),
              validateStatus: (_) => true),
        );
        sw.stop();
        final ok =
            (resp.statusCode ?? 0) >= 200 && (resp.statusCode ?? 0) < 400;
        return {
          ...src,
          'statusText':
              ok ? '${sw.elapsedMilliseconds}ms 可用' : 'HTTP ${resp.statusCode}'
        };
      } catch (_) {
        sw.stop();
        return {...src, 'statusText': '连接超时'};
      }
    }));
  }

  static Future<Map<String, dynamic>?> showDslModal(
      BuildContext context, Map<String, dynamic> act) async {
    final title = '${act['title'] ?? '操作'}';
    final message = '${act['message'] ?? ''}'.trim();
    final submitLabel = '${act['submitLabel'] ?? '确定'}';
    final fields = act['fields'] is List
        ? (act['fields'] as List).whereType<Map>().toList()
        : const <Map>[];
    final controllers = <String, TextEditingController>{};
    final selectValues = <String, String>{};
    final switchValues = <String, bool>{};
    for (final f in fields) {
      final k = '${f['field'] ?? f['key'] ?? ''}'.trim();
      if (k.isEmpty) continue;
      final kind = '${f['type'] ?? 'text'}'.trim().toLowerCase();
      if (kind == 'select') {
        final opts = parseDslSelectOptions(f['options']);
        final def = '${f['defaultValue'] ?? ''}'.trim();
        selectValues[k] = opts.any((o) => o.value == def)
            ? def
            : (opts.isNotEmpty ? opts.first.value : '');
      } else if (kind == 'switch') {
        switchValues[k] = parseDslBoolValue(f['defaultValue']);
      } else {
        controllers[k] =
            TextEditingController(text: '${f['defaultValue'] ?? ''}');
      }
    }

    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => FocusScope(
          autofocus: true,
          child: AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: Text(title,
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (message.isNotEmpty)
                      Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(message,
                              style: const TextStyle(fontSize: 13.5))),
                    for (var i = 0; i < fields.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _buildModalField(
                          ctx: ctx,
                          fieldDef: fields[i],
                          autofocus: i == 0,
                          hasNext: i + 1 < fields.length,
                          controllers: controllers,
                          selectValues: selectValues,
                          switchValues: switchValues,
                          onUpdate: () => setModalState(() {}),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('取消')),
              FilledButton(
                autofocus: fields.isEmpty,
                onPressed: () {
                  final values = <String, dynamic>{
                    for (final entry in controllers.entries)
                      entry.key: entry.value.text.trim(),
                    ...selectValues,
                    ...switchValues,
                  };
                  Navigator.of(ctx).pop(values);
                },
                child: Text(submitLabel),
              ),
            ],
          ),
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

  static Widget _buildModalField({
    required BuildContext ctx,
    required Map fieldDef,
    required bool autofocus,
    required bool hasNext,
    required Map<String, TextEditingController> controllers,
    required Map<String, String> selectValues,
    required Map<String, bool> switchValues,
    required VoidCallback onUpdate,
  }) {
    final key = '${fieldDef['field'] ?? fieldDef['key'] ?? ''}'.trim();
    final label = '${fieldDef['label'] ?? key}';
    final kind = '${fieldDef['type'] ?? 'text'}'.trim().toLowerCase();
    if (kind == 'select') {
      final opts = parseDslSelectOptions(fieldDef['options']);
      final current = selectValues[key];
      return DropdownButtonFormField<String>(
        value: opts.any((o) => o.value == current) ? current : null,
        isExpanded: true,
        decoration: InputDecoration(
            labelText: label,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            isDense: true),
        items: [
          for (final o in opts)
            DropdownMenuItem(
                value: o.value,
                child:
                    Text(o.label, maxLines: 1, overflow: TextOverflow.ellipsis))
        ],
        onChanged: (v) {
          if (v == null) return;
          selectValues[key] = v;
          onUpdate();
        },
      );
    }
    if (kind == 'switch') {
      return SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 6),
        dense: true,
        title: Text(label,
            style:
                const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
        subtitle: '${fieldDef['placeholder'] ?? ''}'.isNotEmpty
            ? Text('${fieldDef['placeholder']}',
                style: const TextStyle(fontSize: 11.5))
            : null,
        value: switchValues[key] ?? false,
        onChanged: (v) {
          switchValues[key] = v;
          onUpdate();
        },
      );
    }
    final isMulti = kind == 'multiline' || fieldDef['multiline'] == true;
    final isPassword = kind == 'password' || fieldDef['obscureText'] == true;
    return TextField(
      autofocus: autofocus,
      obscureText: isPassword,
      maxLines: isPassword ? 1 : (isMulti ? 3 : 1),
      textInputAction: isMulti
          ? TextInputAction.newline
          : (hasNext ? TextInputAction.next : TextInputAction.done),
      controller: controllers[key],
      decoration: InputDecoration(
        labelText: label,
        hintText: '${fieldDef['placeholder'] ?? ''}',
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        isDense: true,
      ),
    );
  }

  static Future<bool> handleOpenHost(
    BuildContext context,
    String target, {
    Map<String, dynamic>? params,
    VoidCallback? onOpenRuleDrawer,
  }) =>
      DslHostNavigationHelper.handleOpenHost(
        context,
        target,
        params: params,
        onOpenRuleDrawer: onOpenRuleDrawer,
      );
}
