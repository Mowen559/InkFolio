import 'package:flutter/material.dart';
import '../../../core/workbench/code_environment_config.dart';
import '../../../core/workbench/code_language.dart';
import '../../components/tv_focusable_card.dart';

/// 代码沙箱环境配置与真实工具链探测弹窗（展示各端真实可行性，绝不虚构环境）
class CodeEnvConfigDialog extends StatefulWidget {
  final CodeEnvironmentConfig initialConfig;
  final Map<CodeLanguage, ToolchainProbeResult> initialProbes;

  const CodeEnvConfigDialog({
    super.key,
    required this.initialConfig,
    required this.initialProbes,
  });

  static Future<CodeEnvironmentConfig?> show(
    BuildContext context, {
    required CodeEnvironmentConfig current,
    required Map<CodeLanguage, ToolchainProbeResult> probes,
  }) {
    return showDialog<CodeEnvironmentConfig>(
      context: context,
      builder: (_) => CodeEnvConfigDialog(initialConfig: current, initialProbes: probes),
    );
  }

  @override
  State<CodeEnvConfigDialog> createState() => _CodeEnvConfigDialogState();
}

class _CodeEnvConfigDialogState extends State<CodeEnvConfigDialog> {
  late final TextEditingController _pyCtrl = TextEditingController(text: widget.initialConfig.pythonPath);
  late final TextEditingController _goCtrl = TextEditingController(text: widget.initialConfig.goPath);
  late final TextEditingController _javacCtrl = TextEditingController(text: widget.initialConfig.javacPath);
  late final TextEditingController _javaCtrl = TextEditingController(text: widget.initialConfig.javaPath);
  late final TextEditingController _remoteUrlCtrl = TextEditingController(text: widget.initialConfig.remoteRunnerUrl);
  late final TextEditingController _remoteTokenCtrl = TextEditingController(text: widget.initialConfig.remoteRunnerToken);
  late bool _preferRemote = widget.initialConfig.preferRemoteForCli;
  late Map<CodeLanguage, ToolchainProbeResult> _probes = Map.of(widget.initialProbes);
  bool _probing = false;

  @override
  void dispose() {
    _pyCtrl.dispose();
    _goCtrl.dispose();
    _javacCtrl.dispose();
    _javaCtrl.dispose();
    _remoteUrlCtrl.dispose();
    _remoteTokenCtrl.dispose();
    super.dispose();
  }

  CodeEnvironmentConfig _buildDraft() => widget.initialConfig.copyWith(
        pythonPath: _pyCtrl.text.trim(),
        goPath: _goCtrl.text.trim(),
        javacPath: _javacCtrl.text.trim(),
        javaPath: _javaCtrl.text.trim(),
        remoteRunnerUrl: _remoteUrlCtrl.text.trim(),
        remoteRunnerToken: _remoteTokenCtrl.text.trim(),
        preferRemoteForCli: _preferRemote,
      );

  Future<void> _reprobe() async {
    setState(() => _probing = true);
    final res = await CodeEnvironmentProbe.probeAll(_buildDraft());
    if (mounted) {
      setState(() {
        _probes = res;
        _probing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDesktop = CodeEnvironmentProbe.isDesktopPlatform;

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.tune_rounded, color: theme.colorScheme.primary, size: 22),
          const SizedBox(width: 8),
          const Text('编译运行环境检测与配置', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Text('当前设备语言支持探测状态', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                  const Spacer(),
                  TvFocusable(
                    borderRadius: BorderRadius.circular(14),
                    onTap: _probing ? null : _reprobe,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_probing)
                            const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2))
                          else
                            Icon(Icons.refresh_rounded, size: 15, color: theme.colorScheme.primary),
                          const SizedBox(width: 4),
                          Text('重新检测', style: TextStyle(fontSize: 12, color: theme.colorScheme.primary)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              for (final lang in CodeLanguage.values) _buildProbeTile(theme, lang, _probes[lang]),
              const SizedBox(height: 16),
              if (isDesktop) ...[
                const Text('本机编译器 / 解释器路径（留空则自动探测 PATH）', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                _buildField('Python 可执行路径（如 python / C:\\Python312\\python.exe）', _pyCtrl),
                const SizedBox(height: 8),
                _buildField('Go 可执行路径（如 go / /usr/local/go/bin/go）', _goCtrl),
                const SizedBox(height: 8),
                _buildField('javac 编译器路径（如 javac）', _javacCtrl),
                const SizedBox(height: 8),
                _buildField('java 运行时路径（如 java）', _javaCtrl),
                const SizedBox(height: 14),
              ],
              const Text('远端执行器 Runner API（iOS / Android 跑 Java / Go / Python 推荐）', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(
                '说明：iOS 系统沙箱禁止应用内衍生子进程及 JIT，Java/Go/Python 在移动端建议接入自建桌面端或容器 Runner（POST {language, code}）。',
                style: TextStyle(fontSize: 11.5, color: theme.hintColor),
              ),
              const SizedBox(height: 8),
              _buildField('远端执行 API 地址（如 http://192.168.x.x:18000/api/code/run）', _remoteUrlCtrl),
              const SizedBox(height: 8),
              _buildField('Bearer Token（可选）', _remoteTokenCtrl),
              const SizedBox(height: 6),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Python / Go / Java 优先使用远端执行器', style: TextStyle(fontSize: 12.5)),
                value: _preferRemote,
                onChanged: (v) => setState(() => _preferRemote = v),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TvFocusable(
          borderRadius: BorderRadius.circular(16),
          onTap: () => Navigator.of(context).pop(),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Text('取消'),
          ),
        ),
        TvFocusable(
          borderRadius: BorderRadius.circular(16),
          onTap: () => Navigator.of(context).pop(_buildDraft()),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(color: theme.colorScheme.primary, borderRadius: BorderRadius.circular(16)),
            child: Text('保存配置', style: TextStyle(color: theme.colorScheme.onPrimary, fontWeight: FontWeight.w700)),
          ),
        ),
      ],
    );
  }

  Widget _buildProbeTile(ThemeData theme, CodeLanguage lang, ToolchainProbeResult? info) {
    final ok = info?.availableLocally ?? false;
    final hasRemote = _remoteUrlCtrl.text.trim().isNotEmpty && !lang.hasEmbeddedMobileRuntime;
    final statusColor = ok ? const Color(0xFF10B981) : (hasRemote ? const Color(0xFF38BDF8) : const Color(0xFFF59E0B));
    final statusText = ok
        ? '${info!.resolvedBinary} · ${info.versionText}'
        : (hasRemote ? '已配置远端 Runner 接管' : (info?.diagnosticNote ?? '待检测'));

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.28),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: statusColor.withOpacity(0.35), width: 0.8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            ok ? Icons.check_circle_rounded : (hasRemote ? Icons.cloud_done_rounded : Icons.warning_amber_rounded),
            size: 16,
            color: statusColor,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(lang.label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                Text(statusText, style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildField(String hint, TextEditingController ctrl) {
    return TextField(
      controller: ctrl,
      style: const TextStyle(fontSize: 12.5),
      decoration: InputDecoration(
        isDense: true,
        labelText: hint,
        labelStyle: const TextStyle(fontSize: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}
