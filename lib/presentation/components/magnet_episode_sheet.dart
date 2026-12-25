import 'package:flutter/material.dart';
import '../../core/device/device_profile.dart';
import '../../core/player/magnet/magnet_manager.dart';
import '../../core/player/magnet/magnet_models.dart';
import 'tv_focusable_card.dart';

/// 磁力解析与种子文件选集弹窗 (支持多引擎热插拔切换、TV 遥控器焦点高亮与手机触控)
class MagnetEpisodeSheet extends StatefulWidget {
  final String magnetUrl;
  final String title;
  final ValueChanged<MagnetStreamResult> onStreamReady;

  const MagnetEpisodeSheet({
    super.key,
    required this.magnetUrl,
    required this.title,
    required this.onStreamReady,
  });

  /// 唤起磁力解析对话框 / 底部抽屉
  static Future<void> show(
    BuildContext context, {
    required String magnetUrl,
    required String title,
    required ValueChanged<MagnetStreamResult> onStreamReady,
  }) {
    final isTv = DeviceProfile.isTv(context);
    final isExpanded = DeviceProfile.isExpanded(context);

    if (isTv || isExpanded) {
      return showDialog(
        context: context,
        barrierDismissible: true,
        builder: (ctx) => Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 580, maxHeight: 600),
            child: MagnetEpisodeSheet(
              magnetUrl: magnetUrl,
              title: title,
              onStreamReady: onStreamReady,
            ),
          ),
        ),
      );
    }

    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => MagnetEpisodeSheet(
        magnetUrl: magnetUrl,
        title: title,
        onStreamReady: onStreamReady,
      ),
    );
  }

  @override
  State<MagnetEpisodeSheet> createState() => _MagnetEpisodeSheetState();
}

class _MagnetEpisodeSheetState extends State<MagnetEpisodeSheet> {
  bool _isLoading = true;
  String _statusMessage = '正在连接 P2P/DHT 节点解析种子元数据...';
  TorrentMetadataResult? _metadata;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _startParse();
  }

  Future<void> _startParse() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _statusMessage = '正在使用 [${MagnetStreamingManager.instance.activeDriver?.name ?? "磁力引擎"}] 解析种子元数据...';
    });

    final res = await MagnetStreamingManager.instance.parseMagnet(widget.magnetUrl);
    if (!mounted) return;

    if (res != null && res.files.isNotEmpty) {
      final videos = res.videoFiles;
      if (videos.length == 1) {
        _playFile(res.torrentPath, videos.first.fileIndex, fileName: videos.first.fileName);
        return;
      }

      setState(() {
        _isLoading = false;
        _metadata = res;
      });
    } else {
      setState(() {
        _isLoading = false;
        _errorMessage = '种子解析超时或无有效视频资源，建议切换其他引擎或更换数据源。';
      });
    }
  }

  Future<void> _playFile(String torrentPath, int fileIndex, {String? fileName}) async {
    setState(() {
      _isLoading = true;
      _statusMessage = '正在开启边下边播本地流代理...';
    });

    final streamRes = await MagnetStreamingManager.instance.startStreaming(torrentPath, fileIndex);
    if (!mounted) return;

    if (streamRes != null && streamRes.streamUrl.isNotEmpty) {
      final enriched = (fileName != null && fileName.isNotEmpty && (streamRes.fileName ?? '').isEmpty)
          ? MagnetStreamResult(
              taskId: streamRes.taskId,
              streamUrl: streamRes.streamUrl,
              engineId: streamRes.engineId,
              fileName: fileName,
            )
          : streamRes;
      Navigator.of(context).pop();
      widget.onStreamReady(enriched);
    } else {
      setState(() {
        _isLoading = false;
        _errorMessage = '创建边下边播代理流失败，请重试或切换引擎。';
      });
    }
  }

  /// 弹出热切换引擎选择器
  void _showDriverSwitchDialog() {
    final drivers = MagnetStreamingManager.instance.getSupportedDrivers();
    showModalBottomSheet(
      context: context,
      backgroundColor: Theme.of(context).dialogBackgroundColor,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Text('切换磁力流媒体解析引擎', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
              ...drivers.map((d) {
                final isCurrent = d.id == MagnetStreamingManager.instance.activeDriverId;
                return ListTile(
                  leading: Icon(
                    d.id == 'thunder' ? Icons.bolt_rounded : Icons.hub_rounded,
                    color: isCurrent ? Theme.of(context).colorScheme.primary : null,
                  ),
                  title: Text(d.name, style: TextStyle(fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal)),
                  subtitle: Text(d.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                  trailing: isCurrent ? const Icon(Icons.check_circle_rounded, color: Colors.green) : null,
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    await MagnetStreamingManager.instance.switchDriver(d.id);
                    if (mounted) {
                      _startParse();
                    }
                  },
                );
              }),
              const SizedBox(height: 12),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);
    final activeDriver = MagnetStreamingManager.instance.activeDriver;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1C1C1E) : Colors.white,
        borderRadius: BorderRadius.circular(isTv ? 20 : 24),
        border: Border.all(
          color: theme.dividerColor.withOpacity(isDark ? 0.08 : 0.12),
          width: 0.8,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(isDark ? 0.4 : 0.15),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 顶部标题栏与引擎热切换
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.electric_bolt_rounded,
                  color: theme.colorScheme.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title.isNotEmpty ? widget.title : '磁力流媒体边下边播',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    InkWell(
                      onTap: _showDriverSwitchDialog,
                      borderRadius: BorderRadius.circular(4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            activeDriver?.name ?? '统一磁力解析引擎',
                            style: TextStyle(fontSize: 11.5, color: theme.colorScheme.primary),
                          ),
                          const SizedBox(width: 4),
                          Icon(Icons.tune_rounded, size: 12, color: theme.colorScheme.primary),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => Navigator.of(context).pop(),
                tooltip: '关闭',
              ),
            ],
          ),
          const SizedBox(height: 16),

          // 内容展示区
          if (_isLoading) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 36),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 36,
                    height: 36,
                    child: CircularProgressIndicator(strokeWidth: 3),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    _statusMessage,
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? Colors.white70 : Colors.black87,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ] else if (_errorMessage != null) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.warning_amber_rounded, size: 40, color: theme.colorScheme.error),
                  const SizedBox(height: 12),
                  Text(
                    _errorMessage!,
                    style: TextStyle(fontSize: 13, color: theme.colorScheme.error),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 12,
                    children: [
                      ElevatedButton.icon(
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: const Text('重试'),
                        onPressed: _startParse,
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                        label: const Text('切换解析引擎'),
                        onPressed: _showDriverSwitchDialog,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ] else if (_metadata != null) ...[
            // 文件列表头部
            Row(
              children: [
                Text(
                  '包含 ${_metadata!.videoFiles.length} 个视频文件',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                Text(
                  '已过滤非视频文件 · 按体积排序',
                  style: TextStyle(fontSize: 11, color: theme.hintColor),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // 剧集/文件列表
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _metadata!.videoFiles.length,
                separatorBuilder: (ctx, index) => const SizedBox(height: 8),
                itemBuilder: (ctx, index) {
                  final file = _metadata!.videoFiles[index];
                  return TvFocusable(
                    onTap: () => _playFile(_metadata!.torrentPath, file.fileIndex, fileName: file.fileName),
                    builder: (context, hasFocus) {
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: hasFocus
                              ? theme.colorScheme.primary.withOpacity(0.15)
                              : (isDark ? const Color(0xFF2C2C2E) : const Color(0xFFF2F2F7)),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: hasFocus
                                ? theme.colorScheme.primary
                                : Colors.transparent,
                            width: 1.5,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.play_circle_outline_rounded,
                              size: 20,
                              color: hasFocus ? theme.colorScheme.primary : theme.hintColor,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                file.fileName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: hasFocus ? FontWeight.bold : FontWeight.normal,
                                  color: hasFocus ? theme.colorScheme.primary : null,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              file.formattedSize,
                              style: TextStyle(fontSize: 11, color: theme.hintColor),
                            ),
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}
