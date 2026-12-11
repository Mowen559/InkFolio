import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/database/app_database.dart';
import '../../../core/sync/lan_sync_service.dart';
import '../../../core/sync/sync_manager.dart';
import '../../../core/toolkits/lan_rpc_host_helper.dart';
import '../../../core/toolkits/neutral_lan_rpc_bridge.dart';

/// 局域网 TVBox / JAR 算力协同节点卡片（手机一键开启算力节点 / 桌面端一键发现配对）
class LanTvboxRelayCard extends StatefulWidget {
  final List<LanPeerDevice> peers;
  final VoidCallback onRefreshPeers;

  const LanTvboxRelayCard({
    super.key,
    required this.peers,
    required this.onRefreshPeers,
  });

  @override
  State<LanTvboxRelayCard> createState() => _LanTvboxRelayCardState();
}

class _LanTvboxRelayCardState extends State<LanTvboxRelayCard> {
  String _pairedEndpoint = '';
  String _localToken = '';
  String _localIp = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  Future<void> _loadState() async {
    final ips = await LanSyncService.instance.getLocalIpAddresses();
    final cfg = AppDatabase.isInitialized ? await NeutralLanRpcBridge.loadConfig() : (endpoint: '', token: '');
    if (!mounted) return;
    setState(() {
      _localIp = ips.isNotEmpty ? ips.first : '127.0.0.1';
      _pairedEndpoint = cfg.endpoint;
      _localToken = NeutralLanRpcBridge.serverToken.isNotEmpty ? NeutralLanRpcBridge.serverToken : cfg.token;
    });
  }

  Future<void> _toggleServer(bool enable) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (!enable) {
        await NeutralLanRpcBridge.stopServer();
      } else {
        final token = AppDatabase.isInitialized ? await NeutralLanRpcBridge.ensureServerToken() : '123456';
        await NeutralLanRpcBridge.startServer(token: token);
        LanSyncService.instance.lanRpcPortProvider =
            () => NeutralLanRpcBridge.isServerRunning ? NeutralLanRpcBridge.serverPort : null;
        if (!LanSyncService.instance.isRunning) {
          await SyncManager.instance.startLanReceiver();
        }
        _localToken = token;
      }
      await _loadState();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _promptPairPeer(LanPeerDevice peer) async {
    final ep = peer.lanRpcEndpoint ?? '';
    if (ep.isEmpty || _busy) return;
    setState(() => _busy = true);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已向 ${peer.deviceName} 发送配对请求，请在手机端点击确认...')),
      );
    }
    final dio = Dio();
    try {
      final res = await LanRpcHostHelper.requestPairPeer(dio, endpoint: ep, title: peer.deviceName);
      if (!mounted) return;
      if (res['ok'] == true) {
        setState(() => _pairedEndpoint = '${res['endpoint'] ?? ep}');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('手机端已确认配对: $_pairedEndpoint')),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${res['error'] ?? '配对未获手机端确认'}')),
        );
      }
    } finally {
      dio.close(force: true);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unpair() async {
    await NeutralLanRpcBridge.saveConfig(endpoint: '', token: '');
    if (mounted) setState(() => _pairedEndpoint = '');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final running = NeutralLanRpcBridge.isServerRunning;
    final relayPeers = widget.peers.where((p) => p.hasLanRpc).toList();
    final localAddr = _localIp.isNotEmpty ? 'http://$_localIp:${NeutralLanRpcBridge.serverPort}' : '';

    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.hub_rounded, color: theme.colorScheme.primary, size: 20),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('TVBox / JAR 局域网算力协同', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                ),
                Switch(value: running, onChanged: _busy ? null : _toggleServer),
              ],
            ),
            Text(
              '手机/盒子开启开关后，电脑端自动发现并把含 .so 的 Android JAR 源转发给手机原生执行。',
              style: TextStyle(fontSize: 12, color: theme.hintColor),
            ),
            if (running && localAddr.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer.withAlpha(70),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('本机节点: $localAddr\n配对码: $_localToken', style: const TextStyle(fontSize: 12.5)),
                    ),
                    IconButton(
                      tooltip: '复制配对码',
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _localToken));
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制配对码')));
                      },
                    ),
                  ],
                ),
              ),
            ],
            if (_pairedEndpoint.isNotEmpty) ...[
              const SizedBox(height: 10),
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.link_rounded, color: Colors.green),
                title: Text('已连接协同节点: $_pairedEndpoint', style: const TextStyle(fontSize: 13)),
                trailing: TextButton(onPressed: _unpair, child: const Text('断开')),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                Text('可用算力节点 (${relayPeers.length})', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
                const Spacer(),
                TextButton.icon(
                  onPressed: widget.onRefreshPeers,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('刷新'),
                ),
              ],
            ),
            for (final peer in relayPeers)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(peer.platform == 'android' ? Icons.phone_android_rounded : Icons.devices_rounded, size: 20),
                title: Text(peer.deviceName, style: const TextStyle(fontSize: 13)),
                subtitle: Text('${peer.lanRpcEndpoint}', style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                trailing: FilledButton.tonal(
                  onPressed: () => _promptPairPeer(peer),
                  child: const Text('一键配对'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
