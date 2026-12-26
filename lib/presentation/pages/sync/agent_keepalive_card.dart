import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../../core/agent/agent_server_lifecycle.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/toolkits/lan_rpc_host_helper.dart';

/// 手机端 MCP 后台保活设置卡片（支持 Android 前台保活 + 电池优化引导 + iOS 诚实提示）
class AgentKeepaliveCard extends StatefulWidget {
  const AgentKeepaliveCard({super.key});

  @override
  State<AgentKeepaliveCard> createState() => _AgentKeepaliveCardState();
}

class _AgentKeepaliveCardState extends State<AgentKeepaliveCard> {
  bool _keepaliveServiceRunning = false;
  bool _ignoringBatteryOpt = true;

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;
  bool get _isIos => !kIsWeb && Platform.isIOS;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshAndroidStatus());
  }

  Future<void> _refreshAndroidStatus() async {
    if (!_isAndroid) return;
    final results = await Future.wait([
      LanRpcHostHelper.isAndroidKeepaliveRunning(),
      LanRpcHostHelper.isIgnoringBatteryOptimizations(),
    ]);
    if (!mounted) return;
    setState(() {
      _keepaliveServiceRunning = results[0];
      _ignoringBatteryOpt = results[1];
    });
  }

  Future<void> _toggleBackgroundKeepAlive(bool val) async {
    await AppSettings.instance.setEnableAgentMcpBackgroundKeepAlive(val);
    await AgentServerLifecycle.instance.syncServerState();
    await _refreshAndroidStatus();
  }

  Future<void> _openBatterySettings() async {
    final ok = await LanRpcHostHelper.openBatteryOptimizationSettings();
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请前往系统设置 → 应用 → 墨海云笈 → 电池，选择「无限制」')),
      );
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (mounted) await _refreshAndroidStatus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bgEnabled = AppSettings.instance.enableAgentMcpBackgroundKeepAlive;

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            key: const ValueKey('agent_mcp_bg_keepalive_switch'),
            title: const Text(
              '后台持续保活',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              _isAndroid
                  ? '开启后退至后台仍维持 MCP 端口监听，并启动 Android 前台保活通知与 Wi-Fi/CPU 防休眠锁'
                  : _isIos
                      ? '开启后退至后台不主动释放 MCP 端口；受 iOS 系统限制，挂起后需保持前台/分屏或开启后台音频维持连接'
                      : '退至后台时继续维持 MCP 端口监听，供本机或局域网 AI 客户端随时连接',
            ),
            value: bgEnabled,
            onChanged: _toggleBackgroundKeepAlive,
          ),
          if (_isAndroid && bgEnabled) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
              child: Row(
                children: [
                  Icon(
                    _ignoringBatteryOpt
                        ? Icons.verified_user_outlined
                        : Icons.battery_alert_outlined,
                    size: 18,
                    color: _ignoringBatteryOpt ? Colors.green : colors.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _keepaliveServiceRunning
                          ? (_ignoringBatteryOpt
                              ? '前台保活运行中 · 已关闭电池优化'
                              : '前台保活运行中 · 建议关闭电池优化防止系统杀后台')
                          : (_ignoringBatteryOpt
                              ? '已关闭电池优化 · 待启动前台保活'
                              : '未加入电池优化白名单，切后台可能被系统冻结断连'),
                      style: TextStyle(fontSize: 12, color: theme.hintColor),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('agent_mcp_battery_opt_btn'),
                    onPressed: _ignoringBatteryOpt
                        ? _refreshAndroidStatus
                        : _openBatterySettings,
                    child: Text(_ignoringBatteryOpt ? '刷新' : '去设置'),
                  ),
                ],
              ),
            ),
          ],
          if (_isIos && bgEnabled) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Text(
                'iOS 提示：系统通常会在退后台约 30 秒后挂起网络端口。如需长时接入 MCP，请使用分屏/前台常亮，或在后台播放音频；切回前台将自动恢复监听。',
                style: TextStyle(fontSize: 11.5, color: colors.outline),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
