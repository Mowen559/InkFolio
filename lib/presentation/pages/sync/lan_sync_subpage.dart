import 'package:flutter/material.dart';
import '../../../core/sync/sync_manager.dart';

/// 局域网极速互传子页面 (家庭 TV / 多设备近场同步)
class LanSyncSubpage extends StatefulWidget {
  const LanSyncSubpage({super.key});

  @override
  State<LanSyncSubpage> createState() => _LanSyncSubpageState();
}

class _LanSyncSubpageState extends State<LanSyncSubpage> {
  final _targetLanController = TextEditingController();
  String? _lanServerAddress;
  bool _isSending = false;

  @override
  void dispose() {
    _targetLanController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isListening = _lanServerAddress != null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('局域网极速互传 (TV/家庭)'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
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
                          child: Text(
                            '近场免密直传',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '在电视端开启接收模式，使用手机或电脑免密直接投送整套规则、收藏与足迹。',
                      style: TextStyle(fontSize: 13, color: theme.hintColor),
                    ),
                    const SizedBox(height: 20),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isListening ? Colors.green.withAlpha(20) : theme.colorScheme.surfaceContainerHighest.withAlpha(75),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isListening ? Colors.green.withAlpha(75) : theme.dividerColor.withAlpha(50),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isListening ? '电视接收模式 (运行中)' : '电视接收模式 (已停止)',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    color: isListening ? Colors.green : null,
                                  ),
                                ),
                                if (isListening)
                                  Text(
                                    '本机服务地址: $_lanServerAddress',
                                    style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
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
                                        SnackBar(
                                          content: Text('收到局域网同步数据: ${result.ruleCount} 个规则已合并'),
                                          backgroundColor: Colors.green,
                                        ),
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
                    const Text('向目标设备发送数据', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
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
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.send_rounded, size: 16),
                          label: const Text('投送'),
                          onPressed: _isSending
                              ? null
                              : () async {
                                  final target = _targetLanController.text.trim();
                                  if (target.isEmpty) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('请输入目标设备地址')),
                                    );
                                    return;
                                  }

                                  final messenger = ScaffoldMessenger.of(context);
                                  setState(() => _isSending = true);
                                  final res = await SyncManager.instance.sendToLanDevice(target);
                                  if (mounted) {
                                    setState(() => _isSending = false);
                                    messenger.showSnackBar(
                                      SnackBar(
                                        content: Text(res.message),
                                        backgroundColor: res.success ? Colors.green : Colors.red,
                                      ),
                                    );
                                  }
                                },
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
