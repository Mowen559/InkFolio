import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../core/dsl/dsl_host_bridge.dart';
import '../../core/engine/catvod/catvod_restricted_fallback_helper.dart';
import '../../core/engine/python/hiker_python_runner.dart';
import '../../core/toolkits/dsl_resource_pack_store.dart';
import '../../core/toolkits/dsl_resource_pack_sync_service.dart';
import '../../core/toolkits/dsl_resource_source_store.dart';
import '../../core/toolkits/live_playlist_catalog_helper.dart';
import '../../core/toolkits/dsl_toolkit_host_actions.dart';
import '../../core/toolkits/toolkit_models.dart';
import 'dsl_resource_edit_dialog.dart';
import 'dsl_resource_manage_sheet.dart';
import 'dsl_resource_pack_edit_sheet.dart';

/// 自由壳资源列表变更作用域：用于卡片菜单编辑/删除后即时刷新页面源列表与片单
class DslSourceMutationScope extends InheritedWidget {
  final String appId;
  final VoidCallback? onSourcesChanged;

  const DslSourceMutationScope({
    super.key,
    required this.appId,
    required super.child,
    this.onSourcesChanged,
  });

  static DslSourceMutationScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DslSourceMutationScope>();

  @override
  bool updateShouldNotify(DslSourceMutationScope oldWidget) =>
      appId != oldWidget.appId ||
      onSourcesChanged != oldWidget.onSourcesChanged;
}

/// 单个 `SourceCard` 右上角「...」管理菜单中枢
class DslSourceCardActions {
  DslSourceCardActions._();

  static Future<void> showMenu(
    BuildContext context, {
    required Map<String, dynamic> record,
    VoidCallback? onActivate,
    VoidCallback? onChanged,
  }) async {
    final id = '${record['id'] ?? record['value'] ?? ''}'.trim();
    final title = '${record['title'] ?? record['label'] ?? '未命名资源'}'.trim();
    final scope = DslSourceMutationScope.maybeOf(context);
    final appId = scope?.appId ?? '';
    final refresh = onChanged ?? scope?.onSourcesChanged;

    if (id == 'whitebox-empty') {
      final changed = await DslToolkitHostActions.handleTarget(
        context,
        'toolkitAddResourceSheet',
        params: {'appId': appId},
      );
      if (changed) refresh?.call();
      return;
    }

    final tkEntry =
        id.isNotEmpty ? await DslResourceSourceStore.findById(id) : null;
    final badge = '${record['badge'] ?? ''}'.trim();
    final recGroup = '${record['group'] ?? ''}'.trim();
    final looksLikePackCard = badge == 'TVBOX 订阅' ||
        recGroup == 'TVBox 订阅' ||
        (tkEntry != null &&
            (tkEntry.packId.isNotEmpty || tkEntry.kind == 'tvbox_cat'));
    DslResourcePack? pack;
    if (tkEntry != null && looksLikePackCard) {
      pack = await DslResourcePackSyncService.ensurePackForLegacyEntry(
        tkEntry,
        groupTitle: title,
        fallbackUrl: '${record['url'] ?? ''}'.trim(),
      );
    }
    final isPackCard = pack != null;
    final isLiveSource = tkEntry?.kind == 'live_playlist';
    if (!context.mounted) return;

    final subtitleText = isPackCard
        ? (pack.subscriptionUrl.isNotEmpty
            ? pack.subscriptionUrl
            : '${pack.badgeLabel} · ${record['statusText'] ?? ''}')
        : '${record['url'] ?? ''}'.trim();

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isPackCard ? pack!.title : title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              if (subtitleText.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  subtitleText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12, color: Theme.of(sheetCtx).hintColor),
                ),
              ],
              const SizedBox(height: 12),
              if (onActivate != null)
                ListTile(
                  leading: const Icon(Icons.check_circle_outline_rounded),
                  title: Text(isLiveSource ? '打开直播选台' : '设为当前使用'),
                  onTap: () async {
                    Navigator.of(sheetCtx).pop();
                    if (appId.isNotEmpty && id.isNotEmpty) {
                      await DslHostBridge.saveAppPref(
                          appId, 'activeSourceId', id);
                    }
                    onActivate();
                  },
                ),
              if (tkEntry != null) ...[
                if (isLiveSource) ...[
                  ListTile(
                    leading: const Icon(Icons.edit_outlined),
                    title: const Text('编辑此直播源'),
                    onTap: () async {
                      Navigator.of(sheetCtx).pop();
                      final res =
                          await DslResourceEditDialog.show(context, tkEntry);
                      if (res != null) {
                        if (context.mounted) {
                          _toast(context, '已保存「${res.title}」');
                        }
                        refresh?.call();
                      }
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.refresh_rounded),
                    title: const Text('刷新频道列表'),
                    onTap: () async {
                      Navigator.of(sheetCtx).pop();
                      try {
                        final channels =
                            await LivePlaylistCatalogHelper.refreshAndPersist(
                          tkEntry,
                          appId: appId,
                        );
                        if (context.mounted) {
                          _toast(context,
                              '已刷新「${tkEntry.title}」，共 ${channels.length} 个频道');
                        }
                        refresh?.call();
                      } catch (error) {
                        if (context.mounted) _toast(context, '刷新失败：$error');
                      }
                    },
                  ),
                  ListTile(
                    leading: Icon(Icons.delete_outline_rounded,
                        color: Colors.red.shade600),
                    title: Text('删除此直播源',
                        style: TextStyle(color: Colors.red.shade600)),
                    onTap: () async {
                      Navigator.of(sheetCtx).pop();
                      final confirmed =
                          await _confirmDelete(context, tkEntry.title);
                      if (!confirmed) return;
                      await DslResourcePackSyncService.deleteEntry(tkEntry.id,
                          appId: appId);
                      if (context.mounted) {
                        _toast(context, '已删除「${tkEntry.title}」');
                      }
                      refresh?.call();
                    },
                  ),
                ],
                if (isPackCard) ...[
                  ListTile(
                    leading: const Icon(Icons.edit_outlined),
                    title: const Text('编辑资源包（主/备订阅链接与更新）'),
                    onTap: () async {
                      Navigator.of(sheetCtx).pop();
                      final changed =
                          await DslResourcePackEditSheet.show(context, pack!);
                      if (changed) refresh?.call();
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.view_list_outlined),
                    title: const Text('管理包内站点'),
                    onTap: () async {
                      Navigator.of(sheetCtx).pop();
                      final changed = await DslResourceManageSheet.show(
                        context,
                        initialPackId: pack!.id,
                        titleOverride: '${pack.title} · 包内站点',
                      );
                      if (changed) refresh?.call();
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.speed_rounded),
                    title: const Text('连接测速与探测'),
                    onTap: () async {
                      Navigator.of(sheetCtx).pop();
                      final msg = await _probeEntry(tkEntry);
                      if (context.mounted) {
                        _toast(context, '${pack!.title}: $msg');
                      }
                    },
                  ),
                  ListTile(
                    leading: Icon(Icons.delete_sweep_outlined,
                        color: Colors.red.shade600),
                    title: Text('删除整个资源包',
                        style: TextStyle(color: Colors.red.shade600)),
                    onTap: () async {
                      Navigator.of(sheetCtx).pop();
                      final confirmed = await _confirmDelete(
                          context, '${pack!.title}（整个资源包）');
                      if (!confirmed) return;
                      final count =
                          await DslResourcePackSyncService.deletePack(pack!.id);
                      if (context.mounted) {
                        _toast(context, '已整包删除「${pack!.title}」（共 $count 条）');
                      }
                      refresh?.call();
                    },
                  ),
                ] else if (!isLiveSource) ...[
                  ListTile(
                    leading: const Icon(Icons.edit_outlined),
                    title: const Text('编辑资源配置'),
                    onTap: () async {
                      Navigator.of(sheetCtx).pop();
                      final res =
                          await DslResourceEditDialog.show(context, tkEntry);
                      if (res != null) {
                        if (context.mounted) {
                          _toast(context, '已保存「${res.title}」');
                        }
                        refresh?.call();
                      }
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.speed_rounded),
                    title: const Text('连接测速与探测'),
                    onTap: () async {
                      Navigator.of(sheetCtx).pop();
                      final msg = await _probeEntry(tkEntry);
                      if (context.mounted) {
                        _toast(context, '${tkEntry.title}: $msg');
                      }
                    },
                  ),
                  ListTile(
                    leading: Icon(Icons.delete_outline_rounded,
                        color: Colors.red.shade600),
                    title: Text('删除此资源',
                        style: TextStyle(color: Colors.red.shade600)),
                    onTap: () async {
                      Navigator.of(sheetCtx).pop();
                      final confirmed =
                          await _confirmDelete(context, tkEntry.title);
                      if (!confirmed) return;
                      await DslResourceSourceStore.remove(tkEntry.id);
                      if (appId.isNotEmpty) {
                        final prefs = await DslHostBridge.loadAppPrefs(appId);
                        if ('${prefs['activeSourceId'] ?? ''}' == tkEntry.id) {
                          await DslHostBridge.saveAppPref(
                              appId, 'activeSourceId', '');
                        }
                      }
                      if (context.mounted) {
                        _toast(context, '已删除「${tkEntry.title}」');
                      }
                      refresh?.call();
                    },
                  ),
                ],
              ] else ...[
                ListTile(
                  leading: const Icon(Icons.tune_rounded),
                  title: const Text('批量管理 / 源显示策略'),
                  onTap: () async {
                    Navigator.of(sheetCtx).pop();
                    final changed = await DslToolkitHostActions.handleTarget(
                      context,
                      'toolkitSourceScope',
                      params: {'appId': appId},
                    );
                    if (changed) refresh?.call();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.extension_outlined),
                  title: const Text('在规则仓库中管理'),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    DslHostBridge.handleOpenHost(context, 'ruleManager');
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static Future<bool> _confirmDelete(BuildContext context, String title) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除资源'),
        content: Text('确定删除「$title」吗？仅移除本地接入配置。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade600),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    return res == true;
  }

  static Future<String> _probeEntry(ToolkitResourceEntry entry) async {
    if (entry.kind == 'tvbox_jar') {
      return Platform.isAndroid ? 'Android 可运行' : '仅 Android 可用';
    }
    if (entry.kind == 'tvbox_cat') {
      final res = await CatVodRestrictedFallbackHelper.probeWithRelay(
          entry.id, entry.baseUrl, Dio());
      return '${res['ok'] == true ? "${res['ms']}ms · " : ""}${res['note'] ?? ''}';
    }
    if (entry.kind == 'tvbox_py') {
      final res = await HikerPythonRunner.dispatch(
          {'action': 'probe', 'pyPath': entry.baseUrl, 'extend': entry.ext});
      return res is Map
          ? '${res['note'] ?? (res['ok'] == true ? '可用' : '异常')}'
          : '探测失败';
    }
    final url = entry.baseUrl.trim();
    if (!url.startsWith('http')) return '本地源就绪';
    final sw = Stopwatch()..start();
    try {
      final resp = await Dio().get<String>(
        url,
        options: Options(
            sendTimeout: const Duration(seconds: 4),
            receiveTimeout: const Duration(seconds: 4),
            validateStatus: (_) => true),
      );
      sw.stop();
      final code = resp.statusCode ?? 0;
      return (code >= 200 && code < 400)
          ? '${sw.elapsedMilliseconds}ms 可用'
          : 'HTTP $code';
    } catch (_) {
      return '连接超时';
    }
  }

  static void _toast(BuildContext context, String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}
