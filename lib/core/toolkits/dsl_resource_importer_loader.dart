import 'package:flutter/material.dart';
import '../dsl/dsl_capability_policy.dart';
import '../dsl/dsl_host_bridge.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../kernel/contribution_registry.dart';
import '../network/http_client.dart';
import 'dsl_app_capability_binding_store.dart';

/// 从已启用 DSL 插件的 `contributes.resourceImporters` 动态装配的「添加资源」条目
class DslContributedImporter {
  final String providerAppId;
  final String section;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color badgeColor;
  final String target;
  final String pipeline;
  final Map<String, dynamic>? modal;

  const DslContributedImporter({
    required this.providerAppId,
    required this.section,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.badgeColor,
    this.target = '',
    this.pipeline = '',
    this.modal,
  });

  static IconData _parseIcon(String name) {
    switch (name.trim()) {
      case 'layers':
        return Icons.layers_rounded;
      case 'sensors':
        return Icons.sensors_rounded;
      case 'folder_zip':
        return Icons.folder_zip_rounded;
      case 'extension':
        return Icons.extension_rounded;
      case 'pets':
        return Icons.pets_rounded;
      case 'cloud':
        return Icons.cloud_queue_rounded;
      default:
        return Icons.add_box_rounded;
    }
  }

  static Color _parseColor(String hex) {
    final clean = hex.trim().replaceFirst('#', '');
    if (clean.length == 6) {
      final v = int.tryParse('FF$clean', radix: 16);
      if (v != null) return Color(v);
    }
    return const Color(0xFF2563EB);
  }

  static Future<List<DslContributedImporter>> loadForHost(String hostAppId) async {
    await DslAppCapabilityBindingStore.ensureLoaded(hostAppId);
    final apps = await DslAppRepository.loadInstalledApps();
    final reg = ContributionRegistry.instance;
    final out = <DslContributedImporter>[];
    for (final pkg in apps) {
      if (!reg.isPackageEnabled(pkg.id)) continue;
      if (DslAppCapabilityBindingStore.isDisabledSync(hostAppId, pkg.id)) continue;
      final raw = pkg.contributes['resourceImporters'];
      if (raw is! List) continue;
      for (final item in raw.whereType<Map>()) {
        final title = '${item['title'] ?? ''}'.trim();
        final target = '${item['target'] ?? ''}'.trim();
        final pipeline = '${item['pipeline'] ?? ''}'.trim();
        if (title.isEmpty || (target.isEmpty && pipeline.isEmpty)) continue;
        out.add(DslContributedImporter(
          providerAppId: pkg.id,
          section: '${item['section'] ?? '扩展能力'}'.trim(),
          title: title,
          subtitle: '${item['subtitle'] ?? ''}'.trim(),
          icon: _parseIcon('${item['icon'] ?? ''}'),
          badgeColor: _parseColor('${item['color'] ?? ''}'),
          target: target,
          pipeline: pipeline,
          modal: item['modal'] is Map ? Map<String, dynamic>.from(item['modal'] as Map) : null,
        ));
      }
    }
    return out;
  }

  static Future<bool> executePipelineImporter(
    BuildContext context,
    DslContributedImporter importer,
  ) async {
    final pkg = await DslAppRepository.resolveAppById(importer.providerAppId);
    if (pkg == null || !pkg.pipelines.containsKey(importer.pipeline)) {
      return false;
    }
    Map<String, dynamic> params = const {};
    if (importer.modal != null && context.mounted) {
      final form = await DslHostBridge.showDslModal(context, importer.modal!);
      if (form == null) return false;
      params = form;
    }
    final exec = DslIsolateExecutor(
      dio: AppHttpClient.instance.directDio,
      appResolver: DslAppRepository.resolveAppById,
      capabilityPolicy: DslCapabilityPolicy.currentPolicy ?? DslCapabilityPolicy.silentTrusted(),
    );
    final out = (await exec.execute(
      pkg,
      importer.pipeline,
      {'params': params, 'state': const {}, 'route': const {}},
      bypassCache: true,
    ))
        .data;
    final count = out is Map && out['items'] is List ? (out['items'] as List).length : 0;
    if (context.mounted) {
      final msg = out is Map && '${out['message'] ?? ''}'.trim().isNotEmpty
          ? '${out['message']}'
          : (count > 0 ? '已通过「${pkg.name}」导入 $count 项资源' : '未解析到有效资源');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: count == 0 ? Colors.red.shade700 : null,
        ),
      );
    }
    return count > 0;
  }
}
