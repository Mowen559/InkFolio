import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/sync/lan_sync_service.dart';
import '../../../core/sync/sync_manager.dart';
import 'lan_sync_cards.dart';
import 'lan_tvbox_relay_card.dart';

/// 局域网极速互传与自动发现子页面 (支持 PC Electron ↔ 手机/TV 免密同步与播放接力)
class LanSyncSubpage extends StatefulWidget {
  final bool autoScanOnInit;
  @visibleForTesting
  final bool? overrideIsRunning;
  @visibleForTesting
  final String? overrideServerAddress;
  @visibleForTesting
  final List<LanPeerDevice>? overridePeers;

  const LanSyncSubpage({
    super.key,
    this.autoScanOnInit = true,
    this.overrideIsRunning,
    this.overrideServerAddress,
    this.overridePeers,
  });

  @override
  State<LanSyncSubpage> createState() => _LanSyncSubpageState();
}

class _LanSyncSubpageState extends State<LanSyncSubpage> {
  final _targetLanController = TextEditingController();
  final LanSyncService _lan = LanSyncService.instance;
  String? _lanServerAddress;
  bool _isSending = false;
  bool _isScanning = false;
  bool _isToggling = false;

  bool get _isListening => widget.overrideIsRunning ?? _lan.isRunning;
  String? get _effectiveAddress => widget.overrideServerAddress ?? _lanServerAddress;
  List<LanPeerDevice> get _effectivePeers => widget.overridePeers ?? _lan.peers;

  @override
  void initState() {
    super.initState();
    _lan.addListener(_onLanChanged);
    _initExistingState();
    if (widget.autoScanOnInit) _scanPeers();
  }

  Future<void> _initExistingState() async {
    if (_lan.isRunning && widget.overrideServerAddress == null) {
      final ips = await _lan.getLocalIpAddresses();
      if (!mounted) return;
      setState(() {
        _lanServerAddress =
            ips.isNotEmpty ? 'http://${ips.first}:${_lan.port}' : 'http://127.0.0.1:${_lan.port}';
      });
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

  Future<void> _toggleReceiver(bool enable) async {
    if (_isToggling) return;
    setState(() => _isToggling = true);
    try {
      if (!enable) {
        await SyncManager.instance.stopLanReceiver();
        if (mounted) setState(() => _lanServerAddress = null);
      } else {
        final addr = await SyncManager.instance.startLanReceiver(
          onReceived: (result) {
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('收到局域网同步: ${result.ruleCount} 条规则已合并'), backgroundColor: Colors.green),
            );
          },
        );
        if (mounted) setState(() => _lanServerAddress = addr);
      }
    } finally {
      if (mounted) setState(() => _isToggling = false);
    }
  }

  Future<void> _copyAddress(String address) async {
    await Clipboard.setData(ClipboardData(text: address));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制本机局域网地址')));
  }

  Future<void> _sendSnapshotTo(String target) async {
    final clean = target.trim();
    if (clean.isEmpty || _isSending) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isSending = true);
    final res = await SyncManager.instance.sendToLanDevice(clean);
    if (!mounted) return;
    setState(() => _isSending = false);
    messenger.showSnackBar(
      SnackBar(content: Text(res.message), backgroundColor: res.success ? Colors.green : Colors.red),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('局域网互传与播放接力')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildIntroHeader(theme),
                const SizedBox(height: 14),
                LanServiceStatusCard(
                  isRunning: _isListening,
                  isToggling: _isToggling,
                  serverAddress: _effectiveAddress,
                  onToggle: _toggleReceiver,
                  onCopyAddress: _copyAddress,
                ),
                const SizedBox(height: 12),
                LanPeersCard(
                  peers: _effectivePeers,
                  isScanning: _isScanning,
                  isSending: _isSending,
                  onScan: _scanPeers,
                  onSendToPeer: _sendSnapshotTo,
                ),
                const SizedBox(height: 12),
                LanManualPushCard(
                  controller: _targetLanController,
                  isSending: _isSending,
                  onSend: () => _sendSnapshotTo(_targetLanController.text),
                ),
                const SizedBox(height: 12),
                LanTvboxRelayCard(peers: _effectivePeers, onRefreshPeers: _scanPeers),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIntroHeader(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withAlpha(24),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(Icons.wifi_tethering_rounded, color: theme.colorScheme.primary, size: 20),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text('近场免密直传 & 跨屏播放接力', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
          ]),
          const SizedBox(height: 6),
          Text(
            '开启接收后，同一 Wi-Fi 下的电脑或手机可自动发现本机，一键投送播放进度或规则/收藏/历史。',
            style: TextStyle(fontSize: 13, color: theme.hintColor, height: 1.4),
          ),
        ],
      ),
    );
  }
}
