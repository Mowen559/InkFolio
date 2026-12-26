import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/network/os_network_diagnostics_service.dart';
import '../../theme/deep_ui_tokens.dart';

/// 无 ICMP 异步网络诊断弹窗。
class OsNetworkDiagnosticsSheet extends StatefulWidget {
  final OsNetworkDiagnosticsService? service;

  const OsNetworkDiagnosticsSheet({super.key, this.service});

  static Future<void> show(BuildContext context, {OsNetworkDiagnosticsService? service}) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => OsNetworkDiagnosticsSheet(service: service),
    );
  }

  @override
  State<OsNetworkDiagnosticsSheet> createState() => _OsNetworkDiagnosticsSheetState();
}

class _OsNetworkDiagnosticsSheetState extends State<OsNetworkDiagnosticsSheet> {
  OsNetworkDiagnosticsService get _service => widget.service ?? OsNetworkDiagnosticsService.instance;
  NetworkDiagnosticReport? _report;
  bool _running = true;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  Future<void> _run() async {
    setState(() => _running = true);
    final res = await _service.runDiagnostics();
    if (!mounted) return;
    setState(() {
      _report = res;
      _running = false;
    });
  }

  Future<void> _copyReport() async {
    final report = _report;
    if (report == null) return;
    await Clipboard.setData(ClipboardData(text: report.toSanitizedSummary()));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('诊断报告已复制')));
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final report = _report;

    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(tokens.radiusCard),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.network_check_rounded, color: tokens.accent, size: 22),
              const SizedBox(width: 10),
              const Expanded(child: Text('网络诊断', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
              TextButton.icon(
                onPressed: _running ? null : _run,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: const Text('重测'),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, size: 20),
                tooltip: '关闭',
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_running && report == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (report != null) ...[
            for (final item in report.items) _buildRow(tokens, item),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: tokens.surfaceSubtle,
                borderRadius: BorderRadius.circular(tokens.radiusSm),
              ),
              child: Text(report.advice, style: TextStyle(fontSize: 12.5, color: tokens.textSecondary)),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _copyReport,
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: const Text('复制脱敏报告'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRow(DeepUiTokens tokens, NetworkDiagnosticItem item) {
    final (icon, color) = switch (item.state) {
      DiagnosticCheckState.ok => (Icons.check_circle_rounded, const Color(0xFF10B981)),
      DiagnosticCheckState.warn => (Icons.warning_amber_rounded, const Color(0xFFF59E0B)),
      DiagnosticCheckState.fail => (Icons.error_rounded, const Color(0xFFEF4444)),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: tokens.textPrimary)),
                Text(item.detail, style: TextStyle(fontSize: 11.5, color: tokens.textMuted), maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          if (item.latencyMs != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: color.withOpacity(0.14), borderRadius: BorderRadius.circular(99)),
              child: Text('${item.latencyMs}ms', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
            ),
        ],
      ),
    );
  }
}
