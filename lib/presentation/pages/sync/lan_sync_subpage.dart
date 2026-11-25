import 'package:flutter/material.dart';
import '../../../core/sync/lan_sync_service.dart';
import '../../../core/sync/sync_manager.dart';

/// 局域网极速互传与自动发现子页面 (支持 PC Electron ↔ 手机/TV 免密同步与播放接力)
class LanSyncSubpage extends StatefulWidget {
  const LanSyncSubpage({super.key});

  @override
  State<LanSyncSubpage> createState() => _LanSyncSubpageState();
}

class _LanSyncSubpageState extends State<LanSyncSubpage> {
  final _targetLanController = TextEditingController();
  final LanSyncService _lan = LanSyncService.instance;
  String? _lanServerAddress;
  bool _isSending = false;
  bool _isScanning = false;

  @override
  void initState() {
    super.initState();
    _lan.addListener(_onLanChanged);
    _initExistingState();
    _scanPeers();
  }

  Future<void> _initExistingState() async {
    if (_lan.isRunning) {
      final ips = await _lan.getLocalIpAddresses();
      if (mounted) {
        setState(() {
          _lanServerAddress = ips.isNotEmpty ? 'http://${ips.first}:${_lan.port}' : 'http://127.0.0.1:${_lan.port}';
        });
      }
    }
  }

  Future<void> _scanPeers() async {
    if (_isScanning) return;
    setState(() => _isScanning = true);
    await _lan.discoverPeers();
    if (mounted) setState(() => _isScanning = false);
  }

  void _onLanChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _lan.removeListener(_onLanChanged);
    _targetLanController.dispose();
    super.dispose();
  }

  Future<void> _sendSnapshotTo(String target) async {
    if (target.trim().isEmpty || _isSending) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isSending = true);
    final res = await SyncManager.instance.sendToLanDevice(target.trim());
    if (!mounted) return;
    setState(() => _isSending = false);
    messenger.showSnackBar(
      SnackBar(content: Text(res.message), backgroundColor: res.success ? Colors.green : Colors.red),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isListening = _lan.isRunning;
    final peers = _lan.peers;

    return Scaffold(
      appBar: AppBar(title: const Text('局域网互传与播放接力 (PC/手机/TV)')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.wifi_tethering_rounded, color: theme.colorScheme.primary, size: 26),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text('近场免密直传 & 跨屏播放接力', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '开启接收后，同一 Wi-Fi 下的电脑 (Electron) 或手机可自动发现本机，一键投送正在播放的视频进度或整套规则/收藏/历史。',
                      style: TextStyle(fontSize: 13, color: theme.hintColor),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isListening ? Colors.green.withAlpha(20) : theme.colorScheme.surfaceContainerHighest.withAlpha(75),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: isListening ? Colors.green.withAlpha(80) : theme.dividerColor.withAlpha(50)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isListening ? '局域网接收与接力服务 (运行中)' : '局域网接收服务 (未开启)',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: isListening ? Colors.green : null),
                                ),
                                if (isListening && _lanServerAddress != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: SelectableText('本机地址: $_lanServerAddress', style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
                                  ),
                              ],
                            ),
                          ),
                          FilledButton.tonal(
                            onPressed: () async {
                              if (isListening) {
                                await SyncManager.instance.stopLanReceiver();
                                setState(() => _lanServerAddress = null);
                              } else {
                                final addr = await SyncManager.instance.startLanReceiver(
                                  onReceived: (result) {
                                    if (mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('收到局域网同步: ${result.ruleCount} 条规则已合并'), backgroundColor: Colors.green),
                                      );
                                    }
                                  },
                                );
                                setState(() => _lanServerAddress = addr);
                              }
                            },
                            child: Text(isListening ? '关闭接收' : '开启接收模式'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        const Text('已发现的局域网设备', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                        const Spacer(),
                        TextButton.icon(
                          onPressed: _isScanning ? null : _scanPeers,
                          icon: _isScanning
                              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.radar_rounded, size: 17),
                          label: const Text('扫描设备'),
                        ),
                      ],
                    ),
                    if (peers.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text('暂未发现在线设备，请确认对端已开启局域网接收模式。', style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
                      )
                    else
                      ...peers.map((p) => ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: CircleAvatar(
                              backgroundColor: theme.colorScheme.primary.withAlpha(28),
                              child: Icon(
                                p.platform.contains('electron') || p.platform.contains('win') ? Icons.computer_rounded : Icons.smartphone_rounded,
                                color: theme.colorScheme.primary,
                              ),
                            ),
                            title: Text(p.deviceName, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                            subtitle: Text('${p.endpoint} · ${p.platform}', style: const TextStyle(fontSize: 12)),
                            trailing: FilledButton.tonalIcon(
                              icon: const Icon(Icons.sync_alt_rounded, size: 16),
                              label: const Text('推送数据'),
                              onPressed: _isSending ? null : () => _sendSnapshotTo(p.endpoint),
                            ),
                          )),
                    const Divider(height: 24),
                    const Text('手动输入地址推送规则/收藏/历史', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _targetLanController,
                            decoration: const InputDecoration(
                              labelText: '目标设备地址',
                              hintText: '如 192.168.1.100:19890',
                              border: OutlineInputBorder(),
                              isDense: true,
                              prefixIcon: Icon(Icons.send_to_mobile_rounded),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        FilledButton.icon(
                          icon: _isSending
                              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.send_rounded, size: 16),
                          label: const Text('投送'),
                          onPressed: _isSending ? null : () => _sendSnapshotTo(_targetLanController.text),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
