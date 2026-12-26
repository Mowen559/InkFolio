import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import '../dsl/dsl_capability_policy.dart';
import '../dsl/dsl_host_bridge.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../network/http_client.dart';
import 'dsl_core_runtime_aliases.dart';
import 'dsl_resource_pack_store.dart';
import 'dsl_resource_source_store.dart';
import 'neutral_worker_runtime_bridge.dart';
import 'toolkit_models.dart';
import 'tvbox_live_parser.dart';

class DslPackSyncResult {
  final bool ok;
  final DslResourcePack pack;
  final int itemCount;
  final String usedUrl;
  final String message;

  const DslPackSyncResult({
    required this.ok,
    required this.pack,
    this.itemCount = 0,
    this.usedUrl = '',
    this.message = '',
  });
}

/// 订阅资源包（TVBox / CatVod / 直播）自动建包、备用地址回退重拉与整包删除中枢
class DslResourcePackSyncService {
  DslResourcePackSyncService._();

  static String inferPackKind({
    required String appId,
    required List<ToolkitResourceEntry> items,
    bool isLiveOnly = false,
  }) {
    if (appId == 'toolkit-catvod-host' || items.any((e) => e.kind == 'tvbox_cat')) {
      return 'catvod';
    }
    if (isLiveOnly || (items.isNotEmpty && items.every((e) => e.kind == 'live_playlist'))) {
      return 'live';
    }
    if (appId == 'toolkit-tvbox-live-hub' || items.any((e) => e.kind.startsWith('tvbox_'))) {
      return 'tvbox';
    }
    return 'custom';
  }

  static String derivePackTitle(String customName, String url, List<ToolkitResourceEntry> items) {
    if (customName.trim().isNotEmpty) return customName.trim();
    final uri = Uri.tryParse(url.trim());
    if (uri != null && uri.host.isNotEmpty) return uri.host;
    if (items.isNotEmpty) return items.first.title;
    return '未命名资源包';
  }

  /// 在 `upsertBatch` 落库时自动创建/关联订阅资源包并标记 `packId`
  static Future<List<ToolkitResourceEntry>> recordBatchImport({
    required String appId,
    required List<ToolkitResourceEntry> entries,
    Map<String, dynamic> params = const {},
  }) async {
    if (entries.isEmpty) return const [];
    final url = '${params['url'] ?? params['repoUrl'] ?? ''}'.trim();
    final explicitPackId = '${params['_packId'] ?? ''}'.trim();
    final syncReplace = params['_syncReplace'] == true;
    final isLiveOnly = params['isLiveOnly'] == true;
    final customName = '${params['customName'] ?? params['name'] ?? ''}'.trim();

    // 仅对来自订阅地址或显式指定 packId 的批量导入建包
    if (url.isEmpty && explicitPackId.isEmpty) {
      await DslResourceSourceStore.upsertAll(entries);
      return entries;
    }

    final kind = inferPackKind(appId: appId, items: entries, isLiveOnly: isLiveOnly);
    final packId = explicitPackId.isNotEmpty ? explicitPackId : TvBoxLiveParser.stableId('pack_$kind', url);
    final existingPack = await DslResourcePackStore.findById(packId);

    final pack = (existingPack ??
            DslResourcePack(
              id: packId,
              kind: kind,
              title: derivePackTitle(customName, url, entries),
              subscriptionUrl: url,
              isLive: kind == 'live',
            ))
        .copyWith(
      title: customName.isNotEmpty ? customName : null,
      subscriptionUrl: url.isNotEmpty && explicitPackId.isEmpty ? url : null,
      isLive: isLiveOnly ? true : null,
    );
    final savedPack = await DslResourcePackStore.upsert(pack);

    final tagged = entries
        .map((e) => e.copyWith(
              packId: savedPack.id,
              group: savedPack.group.isNotEmpty ? savedPack.group : e.group,
              proxyEnabled: savedPack.proxyEnabled || e.proxyEnabled,
            ))
        .toList();

    if (syncReplace) {
      await DslResourceSourcePackOps.replaceByPack(savedPack.id, tagged);
    } else {
      await DslResourceSourceStore.upsertAll(tagged);
    }
    return tagged;
  }

  /// 仅保存资源包元信息并同步分组 / 代理开关到旗下所有条目（不重新拉取网络）
  static Future<DslResourcePack> updatePackMetadataOnly(DslResourcePack pack) async {
    final saved = await DslResourcePackStore.upsert(pack);
    final all = await DslResourceSourceStore.loadAll();
    final members = all.where((e) => e.packId == saved.id).toList();
    if (members.isNotEmpty) {
      final updated = members
          .map((e) => e.copyWith(
                group: saved.group,
                proxyEnabled: saved.proxyEnabled,
              ))
          .toList();
      await DslResourceSourceStore.upsertAll(updated);
    }
    return saved;
  }

  /// 保存订阅包并按「主地址 -> 备用地址」顺序回退拉取更新整包站点
  static Future<DslPackSyncResult> syncPack(
    DslResourcePack pack, {
    Dio? dio,
  }) async {
    final savedPack = await updatePackMetadataOnly(pack);
    final candidates = savedPack.allCandidateUrls;
    if (candidates.isEmpty) {
      return DslPackSyncResult(ok: false, pack: savedPack, message: '未填写有效的订阅地址');
    }

    final appId = savedPack.kind == 'catvod' ? 'toolkit-catvod-host' : 'toolkit-tvbox-live-hub';
    final pkg = await DslAppRepository.resolveAppById(appId);
    final importPipeline = pkg == null
        ? 'importSubscription'
        : DslCoreRuntimeAliases.resolvePipelineName(pkg, appId, 'importSubscription');
    if (pkg == null || !pkg.pipelines.containsKey(importPipeline)) {
      return DslPackSyncResult(ok: false, pack: savedPack, message: '未安装对应订阅解析组件 ($appId)，请先在「能力底座」中安装');
    }

    final exec = DslIsolateExecutor(
      dio: dio ?? AppHttpClient.instance.directDio,
      appResolver: DslAppRepository.resolveAppById,
      capabilityPolicy: DslCapabilityPolicy.currentPolicy ?? DslCapabilityPolicy.silentTrusted(),
    );

    Object? lastErr;
    for (final candidateUrl in candidates) {
      try {
        final out = (await exec.execute(
          pkg,
          importPipeline,
          {
            'params': {
              'url': candidateUrl,
              'customName': savedPack.title,
              'isLiveOnly': savedPack.isLive,
              '_packId': savedPack.id,
              '_syncReplace': true,
            },
            'state': const {},
            'route': const {},
          },
          bypassCache: true,
        )).data;
        final items = out is Map && out['items'] is List ? out['items'] as List : const [];
        if (items.isNotEmpty) {
          final entries = items.whereType<Map>().map((m) => ToolkitResourceEntry.fromJson(Map<String, dynamic>.from(m))).toList();
          unawaited(NeutralWorkerRuntimeBridge.warmupTvboxJarSources(entries, dio: AppHttpClient.instance.dio));
          return DslPackSyncResult(
            ok: true,
            pack: savedPack,
            itemCount: items.length,
            usedUrl: candidateUrl,
            message: candidateUrl == savedPack.subscriptionUrl
                ? '已同步更新 ${items.length} 个站点/条目'
                : '主地址不可用，已通过备用地址同步 ${items.length} 个条目',
          );
        }
        lastErr = '解析结果为空';
      } catch (e) {
        lastErr = e;
      }
    }
    return DslPackSyncResult(
      ok: false,
      pack: savedPack,
      message: '主地址及 ${savedPack.backupUrls.length} 条备用地址均拉取失败: $lastErr',
    );
  }

  /// 本地 ZIP / 目录导入时建包并绑定 `packId`
  static Future<List<ToolkitResourceEntry>> recordLocalPackImport({
    required String kind,
    required String title,
    required String sourcePath,
    required List<ToolkitResourceEntry> entries,
  }) async {
    if (entries.isEmpty) return const [];
    final packId = TvBoxLiveParser.stableId('pack_$kind', sourcePath.isNotEmpty ? sourcePath : title);
    final existing = await DslResourcePackStore.findById(packId);
    final pack = (existing ??
            DslResourcePack(
              id: packId,
              kind: kind,
              title: title.trim().isNotEmpty ? title.trim() : p.basenameWithoutExtension(sourcePath),
              subscriptionUrl: sourcePath,
            ))
        .copyWith(updatedAtMs: DateTime.now().millisecondsSinceEpoch);
    final savedPack = await DslResourcePackStore.upsert(pack);
    final tagged = entries.map((e) => e.copyWith(packId: savedPack.id)).toList();
    await DslResourceSourceStore.upsertAll(tagged);
    unawaited(NeutralWorkerRuntimeBridge.warmupTvboxJarSources(tagged));
    return tagged;
  }

  /// 为尚未绑定 `packId` 的存量条目（如《影客》按 group 聚合的旧 TVBox 订阅或旧猫源）自动归拢建包
  static Future<DslResourcePack?> ensurePackForLegacyEntry(
    ToolkitResourceEntry entry, {
    String groupTitle = '',
    String fallbackUrl = '',
  }) async {
    if (entry.packId.isNotEmpty) {
      return DslResourcePackStore.findById(entry.packId);
    }
    final all = await DslResourceSourceStore.loadAll();
    final effectiveGroup = groupTitle.trim().isNotEmpty ? groupTitle.trim() : entry.group.trim();
    final sameGroup = effectiveGroup.isNotEmpty
        ? all.where((e) => e.packId.isEmpty && e.group.trim() == effectiveGroup && (e.kind == entry.kind || e.kind.startsWith('tvbox_'))).toList()
        : <ToolkitResourceEntry>[entry];
    final members = sameGroup.isNotEmpty ? sameGroup : <ToolkitResourceEntry>[entry];
    final kind = entry.kind == 'tvbox_cat' ? 'catvod' : (entry.kind == 'live_playlist' ? 'live' : 'tvbox');
    final seed = '${effectiveGroup.isNotEmpty ? effectiveGroup : entry.id}|$kind';
    final packId = TvBoxLiveParser.stableId('pack_legacy_$kind', seed);
    final existing = await DslResourcePackStore.findById(packId);
    final subUrl = fallbackUrl.trim().startsWith('http')
        ? fallbackUrl.trim()
        : (entry.baseUrl.trim().startsWith('http') ? entry.baseUrl.trim() : '');
    final pack = existing ??
        DslResourcePack(
          id: packId,
          kind: kind,
          title: effectiveGroup.isNotEmpty ? effectiveGroup : entry.title,
          group: effectiveGroup,
          subscriptionUrl: subUrl,
          isLive: kind == 'live',
        );
    final savedPack = await DslResourcePackStore.upsert(pack);
    final tagged = members.map((e) => e.copyWith(packId: savedPack.id)).toList();
    await DslResourceSourceStore.upsertAll(tagged);
    return savedPack;
  }

  /// 将存量未建包的 `tvbox_cat` 猫源自动归拢为 `catvod` 资源包
  static Future<void> adoptLegacyCatVodEntries() async {
    final all = await DslResourceSourceStore.loadAll(kindFilter: 'tvbox_cat');
    for (final e in all) {
      if (e.packId.isEmpty) {
        await ensurePackForLegacyEntry(e);
      }
    }
  }

  /// 整包删除：移除资源包、旗下全部站点条目，并清理孤立本地 CatVodHub 沙箱目录
  static Future<int> deletePack(String packId) async {
    final cleanId = packId.trim();
    if (cleanId.isEmpty) return 0;
    final removed = await DslResourceSourcePackOps.removeByPack(cleanId);
    await DslResourcePackStore.remove(cleanId);

    // 清理不再被引用的 CatVod 本地沙箱目录
    final remaining = await DslResourceSourceStore.loadAll();
    final stillUsedDirs = remaining.where((e) => e.kind == 'tvbox_cat').map((e) => e.baseUrl.trim()).toSet();
    for (final item in removed) {
      if (item.kind != 'tvbox_cat') continue;
      final dirPath = item.baseUrl.trim();
      if (dirPath.isEmpty || stillUsedDirs.contains(dirPath)) continue;
      try {
        final norm = p.normalize(dirPath);
        if (norm.contains('${p.separator}CatVodHub${p.separator}')) {
          final dir = Directory(norm);
          if (await dir.exists()) await dir.delete(recursive: true);
        }
      } catch (_) {}
    }

    // 清理 activeSourceId 悬空引用
    final removedIds = removed.map((e) => e.id).toSet();
    if (removedIds.isNotEmpty) {
      try {
        final prefs = await DslHostBridge.loadAppPrefs('biecuile-shell-template');
        if (removedIds.contains('${prefs['activeSourceId'] ?? ''}')) {
          await DslHostBridge.saveAppPref('biecuile-shell-template', 'activeSourceId', '');
        }
      } catch (_) {}
    }
    return removed.length;
  }

  /// 只删除选中的资源条目；所属资源包仍有成员时保留资源包。
  static Future<bool> deleteEntry(String sourceId, {String appId = ''}) async {
    final id = sourceId.trim();
    if (id.isEmpty) return false;
    final entry = await DslResourceSourceStore.findById(id);
    if (entry == null) return false;
    await DslResourceSourceStore.remove(id);
    if (entry.packId.isNotEmpty) {
      final members = await DslResourceSourceStore.loadAll();
      if (!members.any((item) => item.packId == entry.packId)) {
        await DslResourcePackStore.remove(entry.packId);
      }
    }
    if (appId.isNotEmpty) {
      final prefs = await DslHostBridge.loadAppPrefs(appId);
      if ('${prefs['activeSourceId'] ?? ''}' == id) {
        await DslHostBridge.saveAppPref(appId, 'activeSourceId', '');
      }
    }
    return true;
  }

  static String buildSharePayload(DslResourcePack pack, List<ToolkitResourceEntry> members) {
    return const JsonEncoder.withIndent('  ').convert({
      'type': 'deepcloud-resource-pack',
      'version': 1,
      'pack': pack.toJson(),
      'items': members.map((e) => e.toJson(redactSecret: true)).toList(),
    });
  }
}
