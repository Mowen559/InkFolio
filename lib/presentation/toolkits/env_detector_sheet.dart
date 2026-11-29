import 'package:flutter/material.dart';
import '../../core/dsl/dsl_host_bridge.dart';
import '../../core/engine/python/python_executable_resolver.dart';
import '../../core/toolkits/runtime_env_detector_service.dart';
import '../../core/workbench/code_environment_config.dart';
import '../components/tv_focusable_card.dart';

/// 轻量化跨端运行环境检测面板（QuickJS / Python / Node.js / Java & Jar）
///
/// 恪守极简客户端原则：不内置重型二进制，仅实时探测并支持配置本机自定义路径。
class EnvDetectorSheet extends StatefulWidget {
  final Future<RuntimeEnvReport> Function()? probeOverride;

  const EnvDetectorSheet({super.key, this.probeOverride});

  static Future<void> show(
    BuildContext context, {
    Future<RuntimeEnvReport> Function()? probeOverride,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => EnvDetectorSheet(probeOverride: probeOverride),
    );
  }

  @override
  State<EnvDetectorSheet> createState() => _EnvDetectorSheetState();
}

class _EnvDetectorSheetState extends State<EnvDetectorSheet> {
  RuntimeEnvReport? _report;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _runProbe();
  }

  Future<void> _runProbe() async {
    setState(() => _loading = true);
    final res = await (widget.probeOverride ?? RuntimeEnvDetectorService.probeAll)();
    if (!mounted) return;
    setState(() {
      _report = res;
      _loading = false;
    });
  }

  Future<void> _editCustomPaths() async {
    final cur = await CodeEnvironmentConfig.load();
    if (!mounted) return;
    final form = await DslHostBridge.showDslModal(context, {
      'title': '配置本机运行时路径（留空则自动探测 PATH）',
      'message': '墨海坚持轻量化原则，不内置 Python / Node / JDK 二进制；如安装于非系统目录，可在此指定可执行文件路径。',
      'submitLabel': '保存并重测',
      'fields': [
        {'field': 'pythonPath', 'label': 'Python 路径', 'defaultValue': cur.pythonPath, 'placeholder': '例如 C:\\Python312\\python.exe'},
        {'field': 'nodePath', 'label': 'Node.js 路径 (CatVod 需 18+)', 'defaultValue': cur.nodePath, 'placeholder': '例如 C:\\Program Files\\nodejs\\node.exe'},
        {'field': 'javaPath', 'label': 'Java (java) 路径', 'defaultValue': cur.javaPath, 'placeholder': '例如 C:\\Program Files\\Java\\jdk-21\\bin\\java.exe'},
        {'field': 'javacPath', 'label': 'Javac 编译器路径（可选）', 'defaultValue': cur.javacPath, 'placeholder': '例如 javac'},
      ],
    });
    if (form == null) return;
    final next = cur.copyWith(
      pythonPath: '${form['pythonPath'] ?? ''}'.trim(),
      nodePath: '${form['nodePath'] ?? ''}'.trim(),
      javaPath: '${form['javaPath'] ?? ''}'.trim(),
      javacPath: '${form['javacPath'] ?? ''}'.trim(),
    );
    await CodeEnvironmentConfig.save(next);
    PythonExecutableResolver.setCustomPythonPath(next.pythonPath);
    if (mounted) await _runProbe();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final sheetBg = isDark ? const Color(0xFF171920) : const Color(0xFFF6F5F0);
    final cardBg = isDark ? const Color(0xFF21242D) : Colors.white;
    final border = isDark ? Colors.white.withOpacity(0.08) : const Color(0xFFE7E4DC);
    final items = _report?.items ?? const <RuntimeEnvItem>[];

    return FocusScope(
      autofocus: true,
      child: Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 580, maxHeight: MediaQuery.sizeOf(context).height * 0.85),
          child: Material(
            color: sheetBg,
            borderRadius: BorderRadius.circular(24),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildHeader(theme),
                Flexible(
                  child: _loading
                      ? const Padding(padding: EdgeInsets.all(42), child: Center(child: CircularProgressIndicator()))
                      : ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(18, 6, 18, 18),
                          itemCount: items.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, idx) => _EnvItemCard(item: items[idx], cardBg: cardBg, border: border),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 14, 10),
      child: Row(
        children: [
          Icon(Icons.health_and_safety_rounded, color: theme.colorScheme.primary, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('运行环境检测', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
                Text(
                  '轻量化宿主：仅内置 QuickJS，外部环境按需复用本机运行时',
                  style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                ),
              ],
            ),
          ),
          if (CodeEnvironmentProbe.isDesktopPlatform)
            TvFocusable(
              borderRadius: BorderRadius.circular(12),
              onTap: _editCustomPaths,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Text('路径配置', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              ),
            ),
          IconButton(
            tooltip: '重新检测',
            onPressed: _loading ? null : _runProbe,
            icon: const Icon(Icons.refresh_rounded, size: 20),
          ),
          IconButton(
            tooltip: '关闭',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded, size: 20),
          ),
        ],
      ),
    );
  }
}

class _EnvItemCard extends StatelessWidget {
  final RuntimeEnvItem item;
  final Color cardBg;
  final Color border;

  const _EnvItemCard({required this.item, required this.cardBg, required this.border});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusColor = item.available ? const Color(0xFF10B981) : const Color(0xFFF59E0B);
    return TvFocusable(
      scaleMultiplier: 1.0,
      borderRadius: BorderRadius.circular(16),
      onTap: () {},
      builder: (_, focused) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: focused ? theme.colorScheme.primary : border, width: focused ? 1.8 : 1.0),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  item.available ? Icons.check_circle_rounded : Icons.warning_amber_rounded,
                  color: statusColor,
                  size: 19,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(item.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: statusColor.withOpacity(0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    item.available ? (item.version.isNotEmpty ? item.version : '已就绪') : '未就绪',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: statusColor),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text('用途：${item.requiredFor}', style: TextStyle(fontSize: 12, color: theme.hintColor)),
            if (item.binaryPath.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text('路径：${item.binaryPath}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
            ],
            if (item.note.isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(item.note, style: const TextStyle(fontSize: 12.2)),
            ],
          ],
        ),
      ),
    );
  }
}
