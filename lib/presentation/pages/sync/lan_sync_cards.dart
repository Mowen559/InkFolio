import 'package:flutter/material.dart';
import '../../../core/sync/lan_sync_service.dart';

/// 局域网互传服务状态卡片
class LanServiceStatusCard extends StatelessWidget {
  final bool isRunning;
  final bool isToggling;
  final String? serverAddress;
  final ValueChanged<bool> onToggle;
  final ValueChanged<String> onCopyAddress;

  const LanServiceStatusCard({
    super.key,
    required this.isRunning,
    required this.isToggling,
    required this.serverAddress,
    required this.onToggle,
    required this.onCopyAddress,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusColor = isRunning ? Colors.green : theme.hintColor;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Container(width: 8, height: 8, decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle)),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('局域网接收与接力服务', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
              ),
              LanStatusBadge(text: isRunning ? '运行中' : '未开启', color: statusColor),
              const SizedBox(width: 6),
              Switch.adaptive(value: isRunning, onChanged: isToggling ? null : onToggle),
            ]),
            if (isRunning && serverAddress != null) _buildAddressBanner(serverAddress!),
          ],
        ),
      ),
    );
  }

  Widget _buildAddressBanner(String addr) {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.green.withAlpha(18),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.green.withAlpha(60)),
      ),
      child: Row(children: [
        Expanded(child: SelectableText('本机地址: $addr', style: const TextStyle(fontSize: 12.5, fontFamily: 'monospace'))),
        IconButton(
          onPressed: () => onCopyAddress(addr),
          icon: const Icon(Icons.copy_rounded, size: 17),
          tooltip: '复制本机地址',
          visualDensity: VisualDensity.compact,
        ),
      ]),
    );
  }
}

/// 已发现的局域网设备列表卡片
class LanPeersCard extends StatelessWidget {
  final List<LanPeerDevice> peers;
  final bool isScanning;
  final bool isSending;
  final VoidCallback onScan;
  final ValueChanged<String> onSendToPeer;

  const LanPeersCard({
    super.key,
    required this.peers,
    required this.isScanning,
    required this.isSending,
    required this.onScan,
    required this.onSendToPeer,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Expanded(child: Text('已发现的局域网设备', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700))),
              TextButton.icon(
                onPressed: isScanning ? null : onScan,
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                icon: isScanning
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.radar_rounded, size: 16),
                label: Text(isScanning ? '扫描中' : '扫描设备'),
              ),
            ]),
            const SizedBox(height: 6),
            if (peers.isEmpty)
              Text('暂未发现在线设备，请确认对端已开启局域网接收模式。', style: TextStyle(fontSize: 12.5, color: theme.hintColor))
            else
              ...List.generate(
                peers.length,
                (i) => Padding(padding: EdgeInsets.only(top: i == 0 ? 4 : 8), child: _buildPeerItem(theme, peers[i])),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPeerItem(ThemeData theme, LanPeerDevice peer) {
    final isDesktop = peer.platform.contains('electron') || peer.platform.contains('win');
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withAlpha(65),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            CircleAvatar(
              radius: 15,
              backgroundColor: theme.colorScheme.primary.withAlpha(26),
              child: Icon(isDesktop ? Icons.computer_rounded : Icons.smartphone_rounded,
                  size: 16, color: theme.colorScheme.primary),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(peer.deviceName,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
            ),
            const SizedBox(width: 8),
            LanStatusBadge(text: peer.platform, color: theme.colorScheme.primary),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: Text(peer.endpoint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontFamily: 'monospace', color: theme.hintColor)),
            ),
            const SizedBox(width: 10),
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                minimumSize: const Size(0, 34),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
              icon: const Icon(Icons.sync_alt_rounded, size: 15),
              label: const Text('推送数据'),
              onPressed: isSending ? null : () => onSendToPeer(peer.endpoint),
            ),
          ]),
        ],
      ),
    );
  }
}

/// 手动输入目标设备地址卡片（窄屏上下堆叠，宽屏水平并排）
class LanManualPushCard extends StatelessWidget {
  static const double _wideLayoutBreakpoint = 460;
  final TextEditingController controller;
  final bool isSending;
  final VoidCallback onSend;

  const LanManualPushCard({
    super.key,
    required this.controller,
    required this.isSending,
    required this.onSend,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final input = TextField(
      controller: controller,
      keyboardType: TextInputType.url,
      textInputAction: TextInputAction.send,
      onSubmitted: (_) => onSend(),
      decoration: const InputDecoration(
        hintText: 'http://192.168.1.100:19890',
        prefixIcon: Icon(Icons.send_to_mobile_rounded, size: 20),
      ),
    );
    final sendButton = FilledButton.icon(
      icon: isSending
          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
          : const Icon(Icons.send_rounded, size: 16),
      label: const Text('投送规则与历史'),
      onPressed: isSending ? null : onSend,
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('手动输入目标地址', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text('未自动发现设备时，可直接输入对端 IP:端口投送规则/收藏/历史', style: TextStyle(fontSize: 12, color: theme.hintColor)),
            const SizedBox(height: 12),
            LayoutBuilder(builder: (context, constraints) {
              if (constraints.maxWidth < _wideLayoutBreakpoint) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [input, const SizedBox(height: 10), sendButton],
                );
              }
              return Row(children: [Expanded(child: input), const SizedBox(width: 12), sendButton]);
            }),
          ],
        ),
      ),
    );
  }
}

/// 轻量状态胶囊徽章
class LanStatusBadge extends StatelessWidget {
  final String text;
  final Color color;

  const LanStatusBadge({super.key, required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withAlpha(24), borderRadius: BorderRadius.circular(999)),
      child: Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color)),
    );
  }
}
