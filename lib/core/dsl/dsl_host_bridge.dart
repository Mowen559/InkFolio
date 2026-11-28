import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/rule_item.dart';
import '../../presentation/pages/detail_page.dart';
import '../../presentation/pages/rules/rule_import_dialog.dart';
import '../database/app_database.dart';
import 'dsl_media_catalog_bridge.dart';

/// DeepPage DSL 宿主只读数据查询、应用级隔离偏好、内嵌模态表单与受控宿主导航桥接
class DslHostBridge {
  static String prefStorageKey(String appId) => 'dsl_app_pref:$appId';

  static Future<Map<String, dynamic>> loadAppPrefs(String appId) async {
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
    final prefs = await loadAppPrefs(appId);
    if (key.trim().isNotEmpty) {
      prefs[key] = value;
      await AppDatabase.instance.putVar(prefStorageKey(appId), jsonEncode(prefs));
    }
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
      case 'installedRules':
        return _loadInstalledSources(appId);
      case 'mediaCatalog':
        return DslMediaCatalogBridge.queryCatalog(step, hostAppId: appId, dio: dio, cancelToken: cancelToken);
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

  static Future<List<Map<String, dynamic>>> _loadInstalledSources(String appId) async {
    final out = <Map<String, dynamic>>[];
    final prefs = await loadAppPrefs(appId);
    final customUrl = '${prefs['custom_vod_url'] ?? ''}'.trim();
    final customName = '${prefs['custom_vod_name'] ?? '自定义 VOD 接口'}'.trim();
    if (customUrl.isNotEmpty) {
      out.add({
        'id': 'custom-cms',
        'title': customName.isNotEmpty ? customName : '自定义接口',
        'badge': 'CMS',
        'statusText': '当前接入',
        'active': true,
        'url': customUrl,
        'metricLeft': 'JSON',
        'metricRight': '直连',
      });
    }
    try {
      final rules = await AppDatabase.instance.getAllRules();
      final activeId = await AppDatabase.instance.getActiveRuleId();
      for (final r in rules) {
        if (r.type == 'rule_interface' || r.type == 'sub_rule' || r.id == appId) continue;
        if (r.isDeepApp && DeepAppPackage.isAppShellSourceJson(r.sourceJson)) continue;
        final isActive = (r.id == activeId || out.isEmpty) && customUrl.isEmpty;
        out.add({
          'id': r.id,
          'value': r.id,
          'label': r.title,
          'title': r.title,
          'badge': r.isDeepApp ? '矩阵/DSL' : ((r.group ?? '').isNotEmpty ? r.group! : '海阔'),
          'statusText': isActive ? '当前使用' : '已就绪',
          'active': isActive,
          'url': r.url,
          'metricLeft': r.isDeepApp ? 'DSL' : '海阔小程序',
          'metricRight': 'v${r.version}',
        });
      }
    } catch (_) {}
    if (out.isEmpty) {
      out.add(const {
        'id': 'whitebox-empty',
        'title': '待接入白盒源',
        'badge': '白盒',
        'statusText': '点击右上角 + 接入源',
        'active': false,
        'url': '',
        'metricLeft': '-',
        'metricRight': '-',
      });
    }
    return out;
  }

  static Future<List<Map<String, dynamic>>> _probeSources(
    dynamic rawSources,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    final list = rawSources is List ? rawSources.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : <Map<String, dynamic>>[];
    if (list.isEmpty) return const [];
    return Future.wait(list.map((src) async {
      final url = '${src['url'] ?? ''}'.trim();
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
                  for (final f in fields)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextField(
                        controller: controllers['${f['field'] ?? ''}'],
                        decoration: InputDecoration(
                          labelText: '${f['label'] ?? f['field'] ?? ''}',
                          hintText: '${f['placeholder'] ?? ''}',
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

  static Future<void> handleOpenHost(
    BuildContext context,
    String target, {
    Map<String, dynamic>? params,
    VoidCallback? onOpenRuleDrawer,
  }) async {
    if (!context.mounted) return;
    switch (target) {
      case 'hikerDetail':
        final srcId = '${params?['sourceId'] ?? ''}'.trim();
        final detailUrl = '${params?['detailUrl'] ?? ''}'.trim();
        if (srcId.isEmpty || detailUrl.isEmpty) return;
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
        }
        return;
      case 'ruleDrawer':
        onOpenRuleDrawer?.call();
        return;
      case 'importDialog':
        RuleImportDialog.showImportDialog(context: context, onReloadRules: () async {});
        return;
      case 'ruleManager':
        await Navigator.of(context).pushNamed('/rules_manager');
        return;
      case 'search':
        await Navigator.of(context).pushNamed('/search');
        return;
      case 'favorites':
        await Navigator.of(context).pushNamed('/favorites_history');
        return;
      case 'sync':
      case 'hostSettings':
        await Navigator.of(context).pushNamed('/sync');
        return;
    }
  }
}
