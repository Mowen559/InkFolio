import 'package:flutter/material.dart';

import '../../core/bootstrap/data_bootstrap_models.dart';
import '../../core/toolkits/runtime_env_models.dart';

/// 根据实时运行环境探测结果判断清单元件是否已在本机满足，避免重复下载已安装环境
class BootstrapRuntimeSmartSelector {
  BootstrapRuntimeSmartSelector._();

  static const Map<String, String> _pyPkgAliases = {'beautifulsoup4': 'bs4'};

  static bool isAlreadySatisfied(BootstrapCatalogItem item, RuntimeEnvReport? report) {
    if (report == null || item.domain != BootstrapDomain.runtimeEnv) return false;
    final rtId = item.runtimeId.trim().toLowerCase();
    final env = report.byId(rtId);
    if (env == null) return false;

    final kind = item.runtimeKind.trim().toLowerCase();
    if (kind == 'trackers') {
      final count = (env.extras['trackerCount'] as num?)?.toInt() ?? 0;
      return count > 0;
    }
    if (kind == 'pip_packages') {
      if (!env.available) return false;
      if (env.missingItems.isEmpty) return true;
      if (item.packages.isEmpty) return false;
      final missingLower = env.missingItems.map((e) => e.toLowerCase()).toSet();
      return !item.packages.any((pkg) {
        final lower = pkg.toLowerCase();
        final alias = _pyPkgAliases[lower] ?? lower;
        return missingLower.contains(lower) || missingLower.contains(alias);
      });
    }
    if (kind == 'tvbox_manifest') {
      return env.available && env.missingItems.isEmpty;
    }
    return env.available;
  }
}

/// 第 1 步顶部「Node / Python / Java / 磁力」实时探测现状展示卡片（不依赖任何能力底座）
class BootstrapRuntimeProbeCard extends StatelessWidget {
  const BootstrapRuntimeProbeCard({
    super.key,
    required this.report,
    required this.isProbing,
    required this.probeError,
    required this.onReprobe,
  });

  final RuntimeEnvReport? report;
  final bool isProbing;
  final String? probeError;
  final VoidCallback onReprobe;

  static const List<String> _orderedIds = ['node', 'python', 'java', 'magnet'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final items = _orderedIds
        .map((id) => report?.byId(id))
        .whereType<RuntimeEnvItem>()
        .toList();

    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: theme.dividerColor.withOpacity(0.45)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: cs.secondaryContainer.withOpacity(0.7),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(Icons.radar_rounded, size: 20, color: cs.secondary),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('本机运行环境现状检测', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                      Text(
                        '不依赖规则仓库能力底座，实时探测 Node / Python / Java / 磁力引擎',
                        style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  key: const ValueKey('runtime_reprobe_btn'),
                  onPressed: isProbing ? null : onReprobe,
                  icon: isProbing
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.refresh_rounded, size: 16),
                  label: Text(isProbing ? '检测中' : '重新检测'),
                ),
              ],
            ),
            const Divider(height: 16),
            if (probeError != null)
              Text('环境检测失败: $probeError', style: theme.textTheme.bodySmall?.copyWith(color: cs.error))
            else if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 10),
                    Text('正在探测本机 Node / Python / Java / 磁力环境...', style: theme.textTheme.bodySmall),
                  ],
                ),
              )
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 560;
                  final cellWidth = wide ? (constraints.maxWidth - 8) / 2 : constraints.maxWidth;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final item in items)
                        SizedBox(width: cellWidth, child: _buildEnvStatusTile(theme, cs, item)),
                    ],
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildEnvStatusTile(ThemeData theme, ColorScheme cs, RuntimeEnvItem item) {
    final isFullReady = item.available && item.missingItems.isEmpty;
    final isPartialReady = item.available && item.missingItems.isNotEmpty;
    final statusColor = isFullReady
        ? Colors.green.shade700
        : (isPartialReady ? Colors.orange.shade700 : cs.onSurfaceVariant);
    final statusLabel = isFullReady
        ? (item.version.isNotEmpty ? item.version : '已就绪')
        : (isPartialReady ? '已就绪 · 缺部分依赖' : '未检测到');
    final detail = isPartialReady
        ? '缺少: ${item.missingItems.join("、")}'
        : (item.installedItems.isNotEmpty
            ? item.installedItems.take(3).join(' · ')
            : (item.note.isNotEmpty ? item.note : item.requiredFor));

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isFullReady
            ? Colors.green.withOpacity(0.06)
            : (isPartialReady ? Colors.orange.withOpacity(0.07) : cs.surfaceContainerHighest.withOpacity(0.35)),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isFullReady
              ? Colors.green.withOpacity(0.35)
              : (isPartialReady ? Colors.orange.withOpacity(0.4) : theme.dividerColor.withOpacity(0.35)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(_iconFor(item.id), size: 16, color: statusColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _labelFor(item.id, item.name),
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: statusColor.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(statusLabel, style: TextStyle(fontSize: 10.5, color: statusColor, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            detail,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  String _labelFor(String id, String fallback) => switch (id) {
        'node' => 'Node.js',
        'python' => 'Python',
        'java' => 'Java / TVBox',
        'magnet' => '磁力引擎',
        _ => fallback,
      };

  IconData _iconFor(String id) => switch (id) {
        'node' => Icons.javascript_rounded,
        'python' => Icons.code_rounded,
        'java' => Icons.coffee_rounded,
        'magnet' => Icons.bolt_rounded,
        _ => Icons.memory_rounded,
      };
}
