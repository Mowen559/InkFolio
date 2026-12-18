import 'package:flutter/material.dart';
import '../../core/toolkits/platform_capability_matrix.dart';
import '../pages/sync/lan_sync_subpage.dart';

/// 跨端显式能力矩阵弹窗：直观对比当前端各能力处于「原生 / 降级 / 局域网协同 / 不支持」并直达配对
class PlatformCapabilityMatrixSheet extends StatefulWidget {
  final PlatformCapabilityReport? initialReport;
  final VoidCallback? onOpenLanPairingOverride;

  const PlatformCapabilityMatrixSheet({
    super.key,
    this.initialReport,
    this.onOpenLanPairingOverride,
  });

  static Future<void> show(
    BuildContext context, {
    PlatformCapabilityReport? initialReport,
    VoidCallback? onOpenLanPairingOverride,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 620),
          child: PlatformCapabilityMatrixSheet(
            initialReport: initialReport,
            onOpenLanPairingOverride: onOpenLanPairingOverride,
          ),
        ),
      ),
    );
  }

  @override
  State<PlatformCapabilityMatrixSheet> createState() => _PlatformCapabilityMatrixSheetState();
}

class _PlatformCapabilityMatrixSheetState extends State<PlatformCapabilityMatrixSheet> {
  PlatformCapabilityReport? _report;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    if (widget.initialReport != null) {
      _report = widget.initialReport;
      _loading = false;
    } else {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final res = await PlatformCapabilityMatrix.evaluateCurrent();
    if (mounted) {
      setState(() {
        _report = res;
        _loading = false;
      });
    }
  }

  void _openLanPairing() {
    Navigator.of(context).pop();
    if (widget.onOpenLanPairingOverride != null) {
      widget.onOpenLanPairingOverride!();
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LanSyncSubpage()));
  }

  (Color bg, Color fg, IconData icon) _styleForLevel(ColorScheme cs, CapabilitySupportLevel level) {
    return switch (level) {
      CapabilitySupportLevel.native => (Colors.green.withOpacity(0.14), Colors.green.shade700, Icons.check_circle_rounded),
      CapabilitySupportLevel.degradedFallback => (cs.secondaryContainer, cs.onSecondaryContainer, Icons.auto_fix_high_rounded),
      CapabilitySupportLevel.lanRelayRequired => (Colors.orange.withOpacity(0.16), Colors.orange.shade800, Icons.hub_rounded),
      CapabilitySupportLevel.unsupported => (cs.errorContainer, cs.onErrorContainer, Icons.block_rounded),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final report = _report;
    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      ),
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.grid_view_rounded, color: cs.primary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '跨端平台能力矩阵${report != null ? " (${report.platform.toUpperCase()})" : ""}',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
              IconButton(icon: const Icon(Icons.refresh_rounded, size: 19), onPressed: _refresh),
              IconButton(icon: const Icon(Icons.close_rounded, size: 19), onPressed: () => Navigator.of(context).pop()),
            ],
          ),
          if (report != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _countPill('原生 ${report.countByLevel(CapabilitySupportLevel.native)}', Colors.green.shade700),
                  _countPill('降级 ${report.countByLevel(CapabilitySupportLevel.degradedFallback)}', cs.primary),
                  _countPill('需协同 ${report.countByLevel(CapabilitySupportLevel.lanRelayRequired)}', Colors.orange.shade800),
                  _countPill(
                    report.hasLanRelay ? '协同节点已连接' : '未配对协同节点',
                    report.hasLanRelay ? Colors.green.shade700 : cs.error,
                  ),
                ],
              ),
            ),
          Flexible(
            child: _loading || report == null
                ? const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator(strokeWidth: 2.5)))
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: report.items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      final it = report.items[i];
                      final st = _styleForLevel(cs, it.level);
                      return Container(
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest.withOpacity(0.5),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(st.$3, size: 16, color: st.$2),
                                const SizedBox(width: 6),
                                Expanded(child: Text(it.title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(color: st.$1, borderRadius: BorderRadius.circular(6)),
                                  child: Text(it.level.label, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: st.$2)),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(it.summary, style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
                            if (it.fallbackHint.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text('建议：${it.fallbackHint}', style: TextStyle(fontSize: 11, color: cs.primary)),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _openLanPairing,
            icon: const Icon(Icons.hub_rounded, size: 17),
            label: Text(report?.hasLanRelay == true ? '管理局域网算力协同节点' : '配对局域网算力协同节点（桌面/Android）'),
          ),
        ],
      ),
    );
  }

  Widget _countPill(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(8)),
        child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color)),
      );
}
