import 'dart:async';
import 'package:flutter/material.dart';
import '../../presentation/dsl/deep_app_host_page.dart';
import '../../presentation/pages/player/player_picture_sheet.dart';
import '../../presentation/pages/sync/appearance_settings_sheet.dart';
import '../../presentation/toolkits/dsl_add_resource_sheet.dart';
import '../../presentation/toolkits/dsl_resource_manage_sheet.dart';
import '../../presentation/toolkits/dsl_shell_source_mount_sheet.dart';
import '../../presentation/toolkits/netdisk_account_login_sheet.dart';
import '../../presentation/toolkits/tmdb_match_and_settings_sheet.dart';
import '../../presentation/toolkits/widget_repo_hub_page.dart';
import '../dsl/dsl_capability_policy.dart';
import '../dsl/dsl_host_bridge.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../network/http_client.dart';
import 'dsl_core_runtime_aliases.dart';
import 'dsl_detail_enrichment_service.dart';
import 'dsl_resource_importer_loader.dart';
import 'dsl_resource_pack_sync_service.dart';
import 'dsl_resource_source_store.dart';
import 'local_resource_import_service.dart';
import 'neutral_lan_rpc_bridge.dart';
import 'neutral_worker_runtime_bridge.dart';
import 'subscription_url_classifier.dart';
import 'tmdb_toolkit_service.dart';
import 'toolkit_models.dart';
import 'tvbox_live_parser.dart';

/// 小程序能力工具包交互弹窗与本地资源批量导入动作中枢
class DslToolkitHostActions {
  DslToolkitHostActions._();

  static Future<bool> handleTarget(
    BuildContext context,
    String target, {
    Map<String, dynamic>? params,
  }) async {
    if (!context.mounted) return false;
    switch (target) {
      case 'toolkitAddResourceSheet':
        final hostAppId = '${params?['appId'] ?? 'biecuile-shell-template'}'.trim();
        final selected = await DslAddResourceSheet.showForHost(
          context,
          hostAppId: hostAppId.isNotEmpty ? hostAppId : 'biecuile-shell-template',
        );
        if (selected == null || !context.mounted) return false;
        final contrib = selected.contributed;
        if (contrib != null && contrib.pipeline.isNotEmpty) {
          try {
            return await DslContributedImporter.executePipelineImporter(context, contrib);
          } catch (e) {
            if (context.mounted) _snack(context, '导入失败: $e', isError: true);
            return false;
          }
        }
        return handleTarget(context, selected.target, params: params);
      case 'toolkitConfigEmby':
        return _promptServerConfig(context, defaultKind: 'emby', title: '连接 Emby 服务器');
      case 'toolkitConfigFnOs':
        return _promptServerConfig(
          context,
          defaultKind: 'fnos',
          allowKindSwitch: true,
          title: '连接 飞牛影视 (fnOS) / Jellyfin',
        );
      case 'toolkitConfigTvBox':
        return _promptTvBoxOrLiveUrl(context, isLive: false);
      case 'toolkitConfigLive':
        return _promptTvBoxOrLiveUrl(context, isLive: true);
      case 'toolkitConfigRemoteSpider':
      case 'toolkitConfigLanRpc':
        return _promptLanRpcConfig(context);
      case 'toolkitConfigNetdisk':
        return _promptNetdiskConfig(context);
      case 'toolkitNetdiskAccount':
        return NetdiskAccountLoginSheet.show(
          context,
          provider: '${params?['provider'] ?? 'quark'}'.trim(),
        );
      case 'toolkitWidgetHub':
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WidgetRepoHubPage()));
        return true;
      case 'toolkitConfigTmdb':
        return TmdbMatchAndSettingsSheet.showSettingsDialog(context);
      case 'toolkitTmdbMatch':
        return (await pickAndBindTmdbMatch(context, params ?? const {})) != null;
      case 'toolkitBatchDownload':
        DslDetailEnrichmentService.openBatchDownloadSheet(context, params ?? const {});
        return true;
      case 'toolkitImportFiles':
        return _runImportWithFeedback(context, () => LocalResourceImportService.pickAndImportFiles());
      case 'toolkitImportLiveFiles':
        return _runImportWithFeedback(context, () => LocalResourceImportService.pickAndImportFiles(liveOnly: true));
      case 'toolkitImportFolder':
        return _runImportWithFeedback(context, () => LocalResourceImportService.pickAndImportDirectory());
      case 'toolkitImportZip':
        return _runImportWithFeedback(context, () => LocalResourceImportService.pickAndImportZip());
      case 'toolkitImportCatVod':
        return _runImportWithFeedback(context, () => LocalResourceImportService.pickAndImportCatVodPackage());
      case 'toolkitManageSources':
        final isCatvodApp = '${params?['appId'] ?? ''}'.trim() == 'toolkit-catvod-host' ||
            '${params?['packKind'] ?? ''}'.trim() == 'catvod';
        return DslResourceManageSheet.show(
          context,
          initialPackKind: isCatvodApp ? 'catvod' : '${params?['packKind'] ?? ''}'.trim(),
          initialPackId: '${params?['packId'] ?? ''}'.trim(),
          initialDomain: '${params?['domain'] ?? ''}'.trim(),
          titleOverride: isCatvodApp ? '已导入猫源资源包' : null,
        );
      case 'toolkitConfigPictureEq':
        await PlayerPictureSheet.show(context);
        return true;
      case 'toolkitEnvDetector':
        final pkg = await DslAppRepository.resolveAppById('toolkit-env-detector');
        if (pkg == null) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('未安装运行环境检测能力底座，请前往规则仓库导入')),
            );
          }
          return false;
        }
        if (!context.mounted) return false;
        final targetPage = '${params?['page'] ?? ''}'.trim();
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => DeepAppHostPage(
              pkg: pkg,
              initialPage: DslCoreRuntimeAliases.resolvePageName(pkg, 'toolkit-env-detector', targetPage),
              routeParams: params ?? const <String, dynamic>{},
            ),
          ),
        );
        return true;
      case 'toolkitAppearance':
        await AppearanceSettingsSheet.show(context);
        return true;
      case 'toolkitSourceScope':
        return DslShellSourceMountSheet.show(
          context,
          appId: '${params?['appId'] ?? 'biecuile-shell-template'}'.trim().isNotEmpty
              ? '${params?['appId'] ?? 'biecuile-shell-template'}'.trim()
              : 'biecuile-shell-template',
        );
      default:
        return false;
    }
  }

  /// 手动选择 TMDB 条目，持久化绑定当前详情页标识，并拉取完整元数据用于立刻回写展示
  static Future<Map<String, dynamic>?> pickAndBindTmdbMatch(
    BuildContext context,
    Map<String, dynamic> params,
  ) async {
    final initialQuery = '${params['query'] ?? params['title'] ?? ''}'.trim();
    final picked = await TmdbMatchAndSettingsSheet.showManualMatchDialog(
      context,
      initialQuery: initialQuery,
    );
    if (picked == null) return null;

    final seed = '${params['bindingSeed'] ?? DslDetailEnrichmentService.buildDetailBindingSeed(params)}'.trim();
    await DslDetailEnrichmentService.saveManualTmdbBinding(seed, picked);

    final tmdbId = '${picked['tmdbId'] ?? picked['id'] ?? ''}'.trim();
    final mediaType = '${picked['mediaType'] ?? 'movie'}'.trim();
    if (tmdbId.isNotEmpty) {
      try {
        return await TmdbToolkitService.fetchDetail(
          AppHttpClient.instance.dio,
          tmdbId: tmdbId,
          mediaType: mediaType == 'tv' ? 'tv' : 'movie',
        );
      } catch (_) {}
    }
    return picked;
  }

  static Future<bool> _runImportWithFeedback(
    BuildContext context,
    Future<LocalResourceImportSummary?> Function() action,
  ) async {
    try {
      final summary = await action();
      if (summary == null || !context.mounted) return false;
      _snack(context, summary.describe());
      return true;
    } catch (e) {
      if (context.mounted) _snack(context, '导入失败: $e', isError: true);
      return false;
    }
  }

  static Future<bool> _promptServerConfig(
    BuildContext context, {
    required String defaultKind,
    required String title,
    bool allowKindSwitch = false,
  }) async {
    final fields = <Map<String, dynamic>>[
      if (allowKindSwitch)
        {'field': 'kind', 'label': '服务类型 (fnos 或 jellyfin)', 'defaultValue': defaultKind, 'placeholder': 'fnos / jellyfin'},
      {'field': 'name', 'label': '名称', 'placeholder': '例如：我的家庭影音库'},
      {'field': 'baseUrl', 'label': '服务器地址', 'placeholder': 'http://192.168.1.x:8096'},
      {'field': 'username', 'label': '账号', 'placeholder': '用户名'},
      {'field': 'secret', 'label': '密码', 'placeholder': '密码（可留空）'},
    ];
    final form = await DslHostBridge.showDslModal(context, {
      'title': title,
      'submitLabel': '保存接入',
      'fields': fields,
    });
    if (form == null) return false;
    final url = '${form['baseUrl'] ?? ''}'.trim();
    if (url.isEmpty) return false;
    final rawKind = allowKindSwitch ? '${form['kind'] ?? defaultKind}'.trim().toLowerCase() : defaultKind;
    final kind = (rawKind == 'jellyfin' || rawKind == 'emby') ? rawKind : 'fnos';
    final name = '${form['name'] ?? ''}'.trim();
    final username = '${form['username'] ?? ''}'.trim();
    final entry = ToolkitResourceEntry(
      id: TvBoxLiveParser.stableId(kind, '$url|$username'),
      kind: kind,
      title: name.isNotEmpty ? name : '$kind (${Uri.tryParse(url)?.host ?? url})',
      baseUrl: url,
      username: username,
      secret: '${form['secret'] ?? ''}'.trim(),
      group: '媒体服务器',
    );
    await DslResourceSourceStore.upsert(entry);
    if (context.mounted) _snack(context, '已接入 ${entry.badgeLabel}「${entry.title}」');
    return true;
  }

  static Future<bool> _promptTvBoxOrLiveUrl(BuildContext context, {required bool isLive}) async {
    final form = await DslHostBridge.showDslModal(context, {
      'title': isLive ? '添加 M3U / TXT 直播频道地址' : '添加 TVBox 订阅 / CMS 接口',
      'submitLabel': '拉取并解析',
      'fields': [
        {'field': 'name', 'label': '源名称（可选）', 'placeholder': isLive ? '例如：高清直播列表' : '例如：自建 TVBox 源'},
        {'field': 'url', 'label': isLive ? '直播列表地址' : 'TVBox JSON / index.js.md5 / .py / .js / CMS・T4 地址', 'placeholder': 'https://...'},
      ],
    });
    if (form == null) return false;
    final url = '${form['url'] ?? ''}'.trim();
    if (url.isEmpty) return false;
    final name = '${form['name'] ?? ''}'.trim();

    try {
      final pkg = await DslAppRepository.resolveAppById('toolkit-tvbox-live-hub');
      if (pkg != null && pkg.pipelines.containsKey('importSubscription')) {
        final exec = DslIsolateExecutor(
          dio: AppHttpClient.instance.directDio,
          appResolver: DslAppRepository.resolveAppById,
          capabilityPolicy: DslCapabilityPolicy.currentPolicy ?? DslCapabilityPolicy.silentTrusted(),
        );
        final out = (await exec.execute(
          pkg,
          'importSubscription',
          {'params': {'url': url, 'customName': name, 'isLiveOnly': isLive}, 'state': const {}, 'route': const {}},
          bypassCache: true,
        )).data;
        if (out is Map && out['mode'] == 'multi_repo' && out['multiRepos'] is List && (out['multiRepos'] as List).isNotEmpty && context.mounted) {
          final repos = (out['multiRepos'] as List).whereType<Map>().toList();
          final pick = await DslHostBridge.showDslModal(context, {
            'title': '检测到多仓订阅，请选择线路',
            'submitLabel': '导入所选单仓',
            'fields': [
              {
                'field': 'repoUrl',
                'label': '仓库线路',
                'type': 'select',
                'defaultValue': repos.first['url'],
                'options': repos.map((r) => {'label': '${r['name']}', 'value': '${r['url']}'}).toList(),
              },
            ],
          });
          final pickedUrl = '${pick?['repoUrl'] ?? ''}'.trim();
          if (pickedUrl.isEmpty) return false;
          final sub = (await exec.execute(
            pkg,
            'importSubscription',
            {'params': {'url': pickedUrl, 'customName': name, 'isLiveOnly': false}, 'state': const {}, 'route': const {}},
            bypassCache: true,
          )).data;
          final items = sub is Map && sub['items'] is List ? (sub['items'] as List) : const [];
          if (items.isNotEmpty) {
            unawaited(NeutralWorkerRuntimeBridge.warmupTvboxJarSources(
              items.whereType<Map>().map((m) => ToolkitResourceEntry.fromJson(Map<String, dynamic>.from(m))),
              dio: AppHttpClient.instance.dio,
            ));
          }
          final count = items.length;
          if (context.mounted) _snack(context, '已通过 DSL 工具包拆解导入 $count 个站点/直播');
          return count > 0;
        }
        final items = out is Map && out['items'] is List ? (out['items'] as List) : const [];
        if (items.isNotEmpty) {
          unawaited(NeutralWorkerRuntimeBridge.warmupTvboxJarSources(
            items.whereType<Map>().map((m) => ToolkitResourceEntry.fromJson(Map<String, dynamic>.from(m))),
            dio: AppHttpClient.instance.dio,
          ));
        }
        final count = items.length;
        if (context.mounted) _snack(context, count > 1 ? '已通过 DSL 工具包拆解导入 $count 个站点/直播' : '已接入「${name.isNotEmpty ? name : url}」');
        return count > 0;
      }

      // 智能嗅探识别（支持 TVBox 单/多仓 JSON、猫源 index.js.md5、.py、.js、M3U/TXT 直播与 CMS/T4）
      final classified = await SubscriptionUrlClassifier.fetchAndClassify(
        url,
        AppHttpClient.instance.directDio,
        customName: name,
        isLiveOnly: isLive,
      );
      if (classified.mode == 'multi_repo' && classified.multiRepos.isNotEmpty && context.mounted) {
        final pick = await DslHostBridge.showDslModal(context, {
          'title': '检测到多仓订阅，请选择线路',
          'submitLabel': '导入所选单仓',
          'fields': [
            {
              'field': 'repoUrl',
              'label': '仓库线路',
              'type': 'select',
              'defaultValue': classified.multiRepos.first['url'],
              'options': classified.multiRepos.map((r) => {'label': '${r['name']}', 'value': '${r['url']}'}).toList(),
            },
          ],
        });
        final pickedUrl = '${pick?['repoUrl'] ?? ''}'.trim();
        if (pickedUrl.isEmpty) return false;
        final sub = await SubscriptionUrlClassifier.fetchAndClassify(
          pickedUrl,
          AppHttpClient.instance.directDio,
          customName: name,
        );
        if (sub.mode == 'unsupported') {
          if (context.mounted) _snack(context, sub.summary, isError: true);
          return false;
        }
        await DslResourcePackSyncService.recordBatchImport(
          appId: 'toolkit-tvbox-live-hub',
          entries: sub.entries,
          params: {'url': pickedUrl, 'customName': name},
        );
        if (context.mounted) _snack(context, sub.summary);
        return sub.entries.isNotEmpty;
      }
      if (classified.mode == 'unsupported') {
        if (context.mounted) _snack(context, classified.summary, isError: true);
        return false;
      }
      final packAppId = classified.detectedKind == 'tvbox_cat' ? 'toolkit-catvod-host' : 'toolkit-tvbox-live-hub';
      await DslResourcePackSyncService.recordBatchImport(
        appId: packAppId,
        entries: classified.entries,
        params: {'url': url, 'customName': name, 'isLiveOnly': isLive},
      );
      if (context.mounted) _snack(context, classified.summary);
      return classified.entries.isNotEmpty;
    } catch (e) {
      if (context.mounted) _snack(context, '导入失败: $e', isError: true);
      return false;
    }
  }

  static Future<bool> _promptNetdiskConfig(BuildContext context) async {
    final form = await DslHostBridge.showDslModal(context, {
      'title': '挂载网盘 / WebDAV / AList',
      'message': '所有账号凭证与 Token 仅保存于本地沙箱，绝不预置或上传任何第三方域名凭证。',
      'submitLabel': '保存挂载',
      'fields': [
        {'field': 'kind', 'label': '驱动类型 (webdav / alist / alipan / quark)', 'defaultValue': 'webdav', 'placeholder': 'webdav'},
        {'field': 'name', 'label': '显示名称', 'placeholder': '例如：家庭 NAS WebDAV'},
        {'field': 'baseUrl', 'label': '服务器地址（阿里云/夸克可留空）', 'placeholder': 'https://dav.example.com/dav'},
        {'field': 'username', 'label': '用户名（WebDAV 需要）', 'placeholder': 'username'},
        {'field': 'secret', 'label': '密码 / Token / Cookie', 'placeholder': '密码、refresh_token 或 Cookie'},
      ],
    });
    if (form == null) return false;
    final kindRaw = '${form['kind'] ?? 'webdav'}'.trim().toLowerCase();
    final kind = const {'webdav', 'alist', 'alipan', 'quark'}.contains(kindRaw) ? kindRaw : 'webdav';
    final baseUrl = '${form['baseUrl'] ?? ''}'.trim();
    final secret = '${form['secret'] ?? ''}'.trim();
    final name = '${form['name'] ?? ''}'.trim();
    if (baseUrl.isEmpty && secret.isEmpty) return false;
    final entry = ToolkitResourceEntry(
      id: TvBoxLiveParser.stableId(kind, '$baseUrl|$name|${form['username'] ?? ''}'),
      kind: kind,
      title: name.isNotEmpty ? name : kind.toUpperCase(),
      baseUrl: baseUrl,
      username: '${form['username'] ?? ''}'.trim(),
      secret: secret,
      group: '网盘挂载',
    );
    await DslResourceSourceStore.upsert(entry);
    if (context.mounted) _snack(context, '已挂载 ${entry.badgeLabel}「${entry.title}」');
    return true;
  }

  static Future<bool> _promptLanRpcConfig(BuildContext context) async {
    final current = await NeutralLanRpcBridge.loadConfig();
    if (!context.mounted) return false;
    final form = await DslHostBridge.showDslModal(context, {
      'title': '局域网协同节点（供跨端 DSL 转发执行）',
      'message': NeutralLanRpcBridge.isServerRunning
          ? '本机协同节点已开启（端口 ${NeutralLanRpcBridge.serverPort}）。'
          : '可填写局域网对端节点地址，或在本机开启协同服务（enableServer=true）。',
      'submitLabel': '保存设置',
      'fields': [
        {'field': 'endpoint', 'label': '远端节点地址（如 http://192.168.1.10:19896）', 'defaultValue': current.endpoint, 'placeholder': 'http://192.168.1.10:19896'},
        {'field': 'token', 'label': '配对口令（可选）', 'defaultValue': current.token, 'placeholder': 'token'},
        {'field': 'enableServer', 'label': '本机开启局域网节点服务 (true / false)', 'defaultValue': NeutralLanRpcBridge.isServerRunning ? 'true' : 'false', 'placeholder': 'false'},
      ],
    });
    if (form == null) return false;
    final endpoint = '${form['endpoint'] ?? ''}'.trim();
    final token = '${form['token'] ?? ''}'.trim();
    final enableServer = '${form['enableServer'] ?? ''}'.trim().toLowerCase() == 'true';
    await NeutralLanRpcBridge.saveConfig(endpoint: endpoint, token: token);
    if (enableServer) {
      final port = await NeutralLanRpcBridge.startServer(token: token);
      if (context.mounted) _snack(context, '局域网协同节点已启动（端口 $port）');
    } else {
      await NeutralLanRpcBridge.stopServer();
      if (context.mounted) _snack(context, '已保存局域网协同配置');
    }
    return true;
  }

  static void _snack(BuildContext context, String msg, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: isError ? Colors.red.shade700 : null),
    );
  }
}
