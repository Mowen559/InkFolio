import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../domain/models/rule.dart';
import '../../presentation/pages/rules/hiker_file_import_helper.dart';
import '../../presentation/pages/rules/rule_import_conflict_dialog.dart';
import '../../presentation/pages/sync/appearance_skin_sections.dart';
import '../database/app_database.dart';
import '../market/import/hiker_python_source_import_helper.dart';
import '../market/rule_import_service.dart';
import '../network/friendly_network_error.dart';
import '../toolkits/dsl_resource_source_store.dart';
import '../toolkits/local_resource_import_service.dart';
import '../toolkits/toolkit_models.dart';
import 'unified_import_models.dart';

/// 统一智能导入执行门面（100% 复用现有各领域导入器，支持可选自定义备注名与分组）。
class UnifiedImportRouter {
  UnifiedImportRouter._();

  static Future<UnifiedImportResult> execute({
    required BuildContext context,
    required UnifiedImportPlan plan,
    UnifiedImportKind? overrideKind,
    String? customTitle,
    String? targetGroup,
    Future<void> Function()? onReloadRules,
    ValueChanged<HikerRule>? onOpenRule,
  }) async {
    final kind = overrideKind ?? plan.kind;
    final cleanTitle = customTitle?.trim() ?? '';
    final cleanGroup = targetGroup?.trim() ?? '';
    try {
      if (kind == UnifiedImportKind.skinPackage) {
        return await _importSkin(context, plan, customTitle: cleanTitle);
      }
      if (kind == UnifiedImportKind.backupArchive ||
          kind == UnifiedImportKind.ruleArchive) {
        if (plan.filePaths.isNotEmpty) {
          final res = await HikerFileImportHelper.importFileFromPath(
            context,
            plan.filePaths.first,
            onImported: onReloadRules,
            onOpenRule: onOpenRule,
          );
          if (res == null) {
            return UnifiedImportResult(success: false, kind: kind, message: '已取消导入');
          }
          if (kind == UnifiedImportKind.ruleArchive && cleanGroup.isNotEmpty) {
            for (final r in res.importedRules) {
              await AppDatabase.instance.updateRuleGroup(r.id, cleanGroup);
            }
            await onReloadRules?.call();
          }
          return UnifiedImportResult(
            success: res.success,
            kind: kind,
            message: res.message,
            count: res.ruleCount + res.assetFileCount,
          );
        }
      }
      if (kind == UnifiedImportKind.pythonSource && plan.filePaths.isNotEmpty) {
        return await _importSourcesWithMeta(
          kind: kind,
          customTitle: cleanTitle,
          targetGroup: cleanGroup,
          run: () async {
            var ok = 0;
            for (final path in plan.filePaths) {
              final r = await HikerPythonSourceImportHelper.importStandalonePyFile(path);
              if (r.success) ok++;
            }
            return (ok, ok > 0 ? '已导入 $ok 个 Python 源' : '未导入任何 Python 源');
          },
        );
      }
      if (kind == UnifiedImportKind.sourcePack && plan.filePaths.isNotEmpty) {
        return await _importSourcesWithMeta(
          kind: kind,
          customTitle: cleanTitle,
          targetGroup: cleanGroup,
          run: () async {
            final summary = plan.filePaths.length == 1 &&
                    plan.filePaths.first.toLowerCase().endsWith('.zip')
                ? await LocalResourceImportService.importZipFile(plan.filePaths.first)
                : await LocalResourceImportService.importPaths(plan.filePaths);
            await onReloadRules?.call();
            return (summary.totalCount, summary.describe());
          },
        );
      }
      if (kind == UnifiedImportKind.livePlaylist && plan.filePaths.isNotEmpty) {
        return await _importSourcesWithMeta(
          kind: kind,
          customTitle: cleanTitle,
          targetGroup: cleanGroup,
          run: () async {
            final summary = await LocalResourceImportService.importLiveFiles(plan.filePaths);
            return (summary.totalCount, summary.describe());
          },
        );
      }
      if (kind == UnifiedImportKind.danmakuApi ||
          kind == UnifiedImportKind.hlsAdRule ||
          kind == UnifiedImportKind.lxMusicSource ||
          kind == UnifiedImportKind.catvodConfig ||
          kind == UnifiedImportKind.tvboxConfig) {
        final raw = plan.rawText?.trim() ?? '';
        if (raw.isEmpty && plan.filePaths.isNotEmpty) {
          return await _importSourcesWithMeta(
            kind: kind,
            customTitle: cleanTitle,
            targetGroup: cleanGroup,
            run: () async {
              final summary = await LocalResourceImportService.importPaths(plan.filePaths);
              await onReloadRules?.call();
              return (summary.totalCount, summary.describe());
            },
          );
        }
        if (raw.startsWith('http://') || raw.startsWith('https://')) {
          return await _addUrlSource(raw, kind, customTitle: cleanTitle, targetGroup: cleanGroup);
        }
      }
      if ((plan.rawText ?? '').trim().isNotEmpty) {
        final res = await RuleImportService.instance.parseAndImport(
          plan.rawText!.trim(),
          targetGroup: cleanGroup.isNotEmpty ? cleanGroup : null,
          useAutoGroupRecommendation: cleanGroup.isEmpty,
          titleOverride: cleanTitle.isNotEmpty ? cleanTitle : null,
          onImportConflict: (conflict) => context.mounted
              ? RuleImportConflictDialog.show(context, conflict)
              : Future<RuleImportConflictResolution?>.value(null),
        );
        if (res.cancelled) {
          return UnifiedImportResult(
            success: false,
            kind: kind,
            count: 0,
            message: '已取消导入',
          );
        }
        if (res.success) await onReloadRules?.call();
        return UnifiedImportResult(
          success: res.success,
          kind: kind,
          count: res.rules.length,
          message: res.message,
        );
      }
      if (plan.filePaths.isNotEmpty) {
        return await _importSourcesWithMeta(
          kind: kind,
          customTitle: cleanTitle,
          targetGroup: cleanGroup,
          run: () async {
            final summary = await LocalResourceImportService.importPaths(plan.filePaths);
            await onReloadRules?.call();
            return (summary.totalCount, summary.describe());
          },
        );
      }
      return UnifiedImportResult(success: false, kind: kind, message: '未发现可导入内容');
    } catch (e) {
      return UnifiedImportResult(
        success: false,
        kind: kind,
        message: FriendlyNetworkError.format(e, fallback: '导入失败，请检查格式或网络'),
      );
    }
  }

  static Future<UnifiedImportResult> _importSourcesWithMeta({
    required UnifiedImportKind kind,
    required String customTitle,
    required String targetGroup,
    required Future<(int, String)> Function() run,
  }) async {
    final needsPatch = customTitle.isNotEmpty || targetGroup.isNotEmpty;
    final beforeIds = needsPatch
        ? (await DslResourceSourceStore.loadAll()).map((e) => e.id).toSet()
        : const <String>{};
    final (count, message) = await run();
    if (needsPatch && count > 0) {
      final added = (await DslResourceSourceStore.loadAll())
          .where((e) => !beforeIds.contains(e.id))
          .toList();
      for (final entry in added) {
        final nextTitle = (customTitle.isNotEmpty && added.length == 1)
            ? customTitle
            : entry.title;
        final nextGroup = targetGroup.isNotEmpty ? targetGroup : entry.group;
        if (nextTitle != entry.title || nextGroup != entry.group) {
          await DslResourceSourceStore.upsert(
            entry.copyWith(title: nextTitle, group: nextGroup),
          );
        }
      }
    }
    return UnifiedImportResult(success: count > 0, kind: kind, count: count, message: message);
  }

  static Future<UnifiedImportResult> _importSkin(
    BuildContext context,
    UnifiedImportPlan plan, {
    required String customTitle,
  }) async {
    var raw = plan.rawText ??
        (plan.filePaths.isNotEmpty ? await File(plan.filePaths.first).readAsString() : '');
    if (raw.trim().isEmpty || !context.mounted) {
      return const UnifiedImportResult(
        success: false,
        kind: UnifiedImportKind.skinPackage,
        message: '皮肤文件内容为空',
      );
    }
    if (customTitle.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          decoded['name'] = customTitle;
          raw = jsonEncode(decoded);
        }
      } catch (_) {}
    }
    final fileName = plan.filePaths.isNotEmpty ? p.basename(plan.filePaths.first) : null;
    final ok = await showDcSkinPreviewAndConfirmDialog(context, rawJson: raw, fileName: fileName);
    return UnifiedImportResult(
      success: ok,
      kind: UnifiedImportKind.skinPackage,
      count: ok ? 1 : 0,
      message: ok ? '已应用并加入本地主题库' : '已取消导入',
    );
  }

  static Future<UnifiedImportResult> _addUrlSource(
    String url,
    UnifiedImportKind kind, {
    required String customTitle,
    required String targetGroup,
  }) async {
    final storeKind = switch (kind) {
      UnifiedImportKind.danmakuApi => 'danmaku_api',
      UnifiedImportKind.hlsAdRule => 'hls_ad_rule',
      UnifiedImportKind.lxMusicSource => 'audio_script',
      UnifiedImportKind.catvodConfig => 'catvod_subscription',
      _ => 'tvbox_subscription',
    };
    final domain = kind == UnifiedImportKind.lxMusicSource ? 'audio' : 'video';
    final displayTitle = customTitle.isNotEmpty
        ? customTitle
        : (Uri.tryParse(url)?.host ?? '外部源');
    await DslResourceSourceStore.upsert(
      ToolkitResourceEntry(
        id: 'smart_${url.hashCode.toRadixString(16)}',
        kind: storeKind,
        title: displayTitle,
        baseUrl: url,
        group: targetGroup,
        domain: domain,
        enabled: true,
      ),
    );
    return UnifiedImportResult(
      success: true,
      kind: kind,
      count: 1,
      message: '已添加${kind.label}：$displayTitle',
    );
  }
}
