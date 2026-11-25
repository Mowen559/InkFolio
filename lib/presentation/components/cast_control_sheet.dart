import 'package:flutter/material.dart';
import '../../core/player/dlna_service.dart';
import '../../core/sync/lan_sync_service.dart';

/// 移动端与桌面端跨设备投屏 (DLNA) + 局域网 PC/手机一键播放接力抽屉
class CastControlSheet extends StatefulWidget {
  final String videoUrl;
  final String title;
  final LanPlaybackHandoffPayload? handoffPayload;
  final VoidCallback onCastStarted;

  const CastControlSheet({
    super.key,
    required this.videoUrl,
    required this.title,
    this.handoffPayload,
    required this.onCastStarted,
  });

  static void show(
    BuildContext context, {
    required String videoUrl,
    required String title,
    LanPlaybackHandoffPayload? handoffPayload,
    required VoidCallback onCastStarted,
  }) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1E1E22),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => CastControlSheet(
        videoUrl: videoUrl,
        title: title,
        handoffPayload: handoffPayload,
        onCastStarted: onCastStarted,
      ),
    );
  }

  @override
  State<CastControlSheet> createState() => _CastControlSheetState();
}

class _CastControlSheetState extends State<CastControlSheet> {
  final DlnaService _dlnaService = DlnaService.instance;
  final LanSyncService _lanService = LanSyncService.instance;
  final TextEditingController _manualIpCtrl = TextEditingController();
  bool _showDeviceList = false;
  bool _scanningLan = false;
  bool _sendingHandoff = false;

  @override
  void initState() {
    super.initState();
    _dlnaService.addListener(_handleStateUpdate);
    _lanService.addListener(_handleStateUpdate);
    if (!_dlnaService.isCasting) {
      _dlnaService.scanDevices();
    }
    _scanLanPeers();
  }

  Future<void> _scanLanPeers() async {
    if (_scanningLan) return;
    setState(() => _scanningLan = true);
    await _lanService.discoverPeers();
    if (mounted) setState(() => _scanningLan = false);
  }

  @override
  void dispose() {
    _dlnaService.removeListener(_handleStateUpdate);
    _lanService.removeListener(_handleStateUpdate);
    _manualIpCtrl.dispose();
    super.dispose();
  }

  void _handleStateUpdate() {
    if (mounted) setState(() {});
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _sendLanHandoffTo(String endpoint) async {
    if (_sendingHandoff || endpoint.trim().isEmpty) return;
    setState(() => _sendingHandoff = true);
    final payload = widget.handoffPayload ??
        LanPlaybackHandoffPayload(title: widget.title, videoUrl: widget.videoUrl);
    final messenger = ScaffoldMessenger.of(context);
    final (ok, msg) = await _lanService.sendPlaybackHandoff(endpoint, payload);
    if (!mounted) return;
    setState(() => _sendingHandoff = false);
    if (ok) {
      widget.onCastStarted();
      Navigator.pop(context);
    }
    messenger.showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: ok ? Colors.green : Colors.redAccent),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isCasting = _dlnaService.isCasting;
    final activeDevice = _dlnaService.activeDevice;
    final maxH = (MediaQuery.sizeOf(context).height * 0.80).clamp(280.0, 620.0);

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              if (isCasting && !_showDeviceList)
                _buildCastingController(activeDevice)
              else ...[
                _buildLanHandoffSection(),
                const Divider(color: Colors.white12, height: 24),
                _buildDeviceScanner(),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLanHandoffSection() {
    final peers = _lanService.peers;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.devices_other_rounded, color: Colors.cyanAccent, size: 19),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                '局域网一键接力 (投送到 PC / 手机续播)',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: '重新搜索局域网设备',
              icon: _scanningLan
                  ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.cyanAccent))
                  : const Icon(Icons.refresh_rounded, color: Colors.white70, size: 19),
              onPressed: _scanningLan ? null : _scanLanPeers,
            ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          '同一 Wi-Fi 免登录直连，自动携带当前集数、选集列表与播放秒数',
          style: TextStyle(fontSize: 11.5, color: Colors.white54),
        ),
        const SizedBox(height: 10),
        if (peers.isNotEmpty)
          ...peers.map((p) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  radius: 17,
                  backgroundColor: Colors.cyan.withAlpha(45),
                  child: Icon(
                    p.platform.contains('electron') || p.platform.contains('win') || p.platform.contains('mac')
                        ? Icons.computer_rounded
                        : Icons.smartphone_rounded,
                    color: Colors.cyanAccent,
                    size: 18,
                  ),
                ),
                title: Text(p.deviceName, style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600)),
                subtitle: Text(p.endpoint, style: const TextStyle(color: Colors.white38, fontSize: 11)),
                trailing: FilledButton.tonal(
                  style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                  onPressed: _sendingHandoff ? null : () => _sendLanHandoffTo(p.endpoint),
                  child: const Text('接力续播', style: TextStyle(fontSize: 12)),
                ),
              ))
        else
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Text(
              '暂未自动发现设备（请确认目标电脑/手机已在「局域网同步」中开启接收，或直接输入 IP 投送）',
              style: TextStyle(fontSize: 11.5, color: Colors.white38),
            ),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _manualIpCtrl,
                style: const TextStyle(color: Colors.white, fontSize: 12.5),
                decoration: InputDecoration(
                  hintText: '手动输入对端 IP，如 192.168.1.88:19890',
                  hintStyle: const TextStyle(color: Colors.white38, fontSize: 12),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  filled: true,
                  fillColor: Colors.white10,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                ),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                backgroundColor: Colors.cyanAccent.shade700,
                foregroundColor: Colors.white,
              ),
              onPressed: _sendingHandoff ? null : () => _sendLanHandoffTo(_manualIpCtrl.text),
              child: const Text('投送'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCastingController(DlnaDevice? device) {
    final pos = _dlnaService.position;
    final dur = _dlnaService.duration;
    final maxSec = dur.inSeconds > 0 ? dur.inSeconds.toDouble() : 100.0;
    final curSec = pos.inSeconds.toDouble().clamp(0.0, maxSec);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '正在投屏至: ${device?.name ?? "大屏电视"}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
            ),
            TextButton.icon(
              icon: const Icon(Icons.swap_horiz, size: 16, color: Colors.white70),
              label: const Text('换设备', style: TextStyle(color: Colors.white70)),
              onPressed: () {
                setState(() => _showDeviceList = true);
                _dlnaService.scanDevices();
              },
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: Colors.white60)),
        Slider(
          value: curSec,
          max: maxSec,
          onChanged: (v) => _dlnaService.seek(Duration(seconds: v.toInt())),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(_formatDuration(pos), style: const TextStyle(fontSize: 11, color: Colors.white54)),
            Text(_formatDuration(dur), style: const TextStyle(fontSize: 11, color: Colors.white54)),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                icon: Icon(_dlnaService.isPlaying ? Icons.pause : Icons.play_arrow, size: 20),
                label: Text(_dlnaService.isPlaying ? '暂停' : '继续播放'),
                onPressed: () => _dlnaService.isPlaying ? _dlnaService.pause() : _dlnaService.resume(),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade900.withAlpha(110), foregroundColor: Colors.redAccent),
                icon: const Icon(Icons.stop, size: 20),
                label: const Text('退出投屏'),
                onPressed: () async {
                  await _dlnaService.stopCast();
                  if (mounted) Navigator.pop(context);
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDeviceScanner() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('DLNA 投屏到大屏电视', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.refresh, color: _dlnaService.isScanning ? Colors.white38 : Colors.white),
              onPressed: _dlnaService.isScanning ? null : () => _dlnaService.scanDevices(),
            ),
          ],
        ),
        if (_dlnaService.isScanning && _dlnaService.devices.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: Text('正在扫描局域网 UPnP 电视设备...', style: TextStyle(fontSize: 12.5, color: Colors.white60))),
          )
        else if (_dlnaService.devices.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Center(child: Text('暂未发现 DLNA 电视设备', style: TextStyle(fontSize: 12.5, color: Colors.white38))),
          )
        else
          ..._dlnaService.devices.map((dev) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(radius: 17, backgroundColor: Colors.white12, child: Icon(Icons.tv, color: Colors.white, size: 18)),
                title: Text(dev.name, style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600)),
                subtitle: Text(dev.ip, style: const TextStyle(color: Colors.white38, fontSize: 11)),
                trailing: ElevatedButton(
                  style: ElevatedButton.styleFrom(visualDensity: VisualDensity.compact),
                  child: const Text('投屏'),
                  onPressed: () async {
                    Navigator.pop(context);
                    widget.onCastStarted();
                    await _dlnaService.startCast(device: dev, videoUrl: widget.videoUrl, title: widget.title);
                  },
                ),
              )),
      ],
    );
  }
}
