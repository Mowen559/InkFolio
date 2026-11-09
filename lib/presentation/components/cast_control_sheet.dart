import 'package:flutter/material.dart';
import '../../core/player/dlna_service.dart';

/// 移动端与 TV 跨端 DLNA 投屏与控制大厅抽屉
class CastControlSheet extends StatefulWidget {
  final String videoUrl;
  final String title;
  final VoidCallback onCastStarted;

  const CastControlSheet({
    super.key,
    required this.videoUrl,
    required this.title,
    required this.onCastStarted,
  });

  static void show(
    BuildContext context, {
    required String videoUrl,
    required String title,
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
        onCastStarted: onCastStarted,
      ),
    );
  }

  @override
  State<CastControlSheet> createState() => _CastControlSheetState();
}

class _CastControlSheetState extends State<CastControlSheet> {
  final DlnaService _dlnaService = DlnaService.instance;
  bool _showDeviceList = false;

  @override
  void initState() {
    super.initState();
    _dlnaService.addListener(_handleStateUpdate);
    if (!_dlnaService.isCasting) {
      _dlnaService.scanDevices();
    }
  }

  @override
  void dispose() {
    _dlnaService.removeListener(_handleStateUpdate);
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

  @override
  Widget build(BuildContext context) {
    final isCasting = _dlnaService.isCasting;
    final activeDevice = _dlnaService.activeDevice;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 顶部提手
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
            const SizedBox(height: 16),

            if (isCasting && !_showDeviceList)
              _buildCastingController(activeDevice)
            else
              _buildDeviceScanner(),
          ],
        ),
      ),
    );
  }

  /// 状态 A: 正在投屏控制面板 (双向实时控制)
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
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.greenAccent,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '正在投屏至: ${device?.name ?? "大屏电视"}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ],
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
        const SizedBox(height: 8),
        Text(
          widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, color: Colors.white60),
        ),
        const SizedBox(height: 16),

        // 进度条与时间
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            activeTrackColor: Theme.of(context).colorScheme.primary,
            inactiveTrackColor: Colors.white24,
            thumbColor: Colors.white,
          ),
          child: Slider(
            value: curSec,
            max: maxSec,
            onChanged: (v) {
              _dlnaService.seek(Duration(seconds: v.toInt()));
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _formatDuration(pos),
                style: const TextStyle(fontSize: 11, color: Colors.white54),
              ),
              Text(
                _formatDuration(dur),
                style: const TextStyle(fontSize: 11, color: Colors.white54),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // 按钮栏 (暂停/继续、断开)
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  backgroundColor: Colors.white12,
                  foregroundColor: Colors.white,
                ),
                icon: Icon(
                  _dlnaService.isPlaying ? Icons.pause : Icons.play_arrow,
                  size: 20,
                ),
                label: Text(_dlnaService.isPlaying ? '暂停' : '继续播放'),
                onPressed: () {
                  if (_dlnaService.isPlaying) {
                    _dlnaService.pause();
                  } else {
                    _dlnaService.resume();
                  }
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  backgroundColor: Colors.red.shade900.withOpacity(0.4),
                  foregroundColor: Colors.redAccent,
                ),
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

  /// 状态 B: 局域网大屏设备发现列表
  Widget _buildDeviceScanner() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              '投屏到大屏电视',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            IconButton(
              icon: Icon(
                Icons.refresh,
                color: _dlnaService.isScanning ? Colors.white38 : Colors.white,
              ),
              onPressed: _dlnaService.isScanning
                  ? null
                  : () => _dlnaService.scanDevices(),
            ),
          ],
        ),
        const SizedBox(height: 8),

        if (_dlnaService.isScanning && _dlnaService.devices.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70),
                  ),
                  SizedBox(width: 12),
                  Text('正在扫描局域网 UPnP 渲染设备...',
                      style: TextStyle(fontSize: 13, color: Colors.white60)),
                ],
              ),
            ),
          )
        else if (_dlnaService.devices.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Column(
                children: [
                  Icon(Icons.tv_off, size: 40, color: Colors.white24),
                  const SizedBox(height: 8),
                  const Text('未发现大屏设备',
                      style: TextStyle(fontSize: 13, color: Colors.white60)),
                  const SizedBox(height: 4),
                  const Text('请确保电视已开机且与手机连接同一 Wi-Fi',
                      style: TextStyle(fontSize: 11, color: Colors.white38)),
                ],
              ),
            ),
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: _dlnaService.devices.length,
              itemBuilder: (_, idx) {
                final dev = _dlnaService.devices[idx];
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const CircleAvatar(
                    backgroundColor: Colors.white12,
                    child: Icon(Icons.tv, color: Colors.white, size: 20),
                  ),
                  title: Text(
                    dev.name,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    dev.ip,
                    style: const TextStyle(color: Colors.white38, fontSize: 11),
                  ),
                  trailing: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    child: const Text('投屏'),
                    onPressed: () async {
                      Navigator.pop(context);
                      widget.onCastStarted();
                      final ok = await _dlnaService.startCast(
                        device: dev,
                        videoUrl: widget.videoUrl,
                        title: widget.title,
                      );
                      if (ok) {
                        debugPrint('[DLNA] 投屏成功: ${dev.name}');
                      }
                    },
                  ),
                );
              },
            ),
          ),

        if (_dlnaService.isCasting)
          Center(
            child: TextButton(
              child: const Text('返回正在投屏控制面板'),
              onPressed: () => setState(() => _showDeviceList = false),
            ),
          ),
      ],
    );
  }
}
