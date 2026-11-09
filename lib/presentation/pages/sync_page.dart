import 'package:flutter/material.dart';
import '../../core/auth/cloud_auth_service.dart';
import '../../core/device/device_profile.dart';
import '../../core/sync/sync_manager.dart';
import '../../core/sync/sync_models.dart';
import '../../core/sync/webdav_sync_service.dart';
import '../components/tv_focusable_card.dart';

/// 全端数据同步与端云协同控制台 (支持云端账号、WebDAV 私有云与局域网直连)
class SyncPage extends StatefulWidget {
  const SyncPage({super.key});

  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  final _urlController = TextEditingController();
  final _userController = TextEditingController();
  final _passController = TextEditingController();
  final _dirController = TextEditingController();
  final _targetLanController = TextEditingController();

  final _cloudUserCtrl = TextEditingController();
  final _cloudPassCtrl = TextEditingController();

  bool _autoSync = false;
  String? _lanServerAddress;
  bool _isTestingConnection = false;
  bool _isCloudLoggingIn = false;

  @override
  void initState() {
    super.initState();
    _loadConfig();
    CloudAuthService.instance.addListener(_onAuthUpdate);
  }

  @override
  void dispose() {
    CloudAuthService.instance.removeListener(_onAuthUpdate);
    super.dispose();
  }

  void _onAuthUpdate() {
    if (mounted) setState(() {});
  }

  void _loadConfig() {
    final cfg = SyncManager.instance.webDavConfig;
    _urlController.text = cfg.url;
    _userController.text = cfg.username;
    _passController.text = cfg.password;
    _dirController.text = cfg.remoteDir;
    _autoSync = cfg.autoSyncOnStartup;
  }

  Future<void> _saveConfig() async {
    final cfg = WebDavConfig(
      url: _urlController.text.trim(),
      username: _userController.text.trim(),
      password: _passController.text.trim(),
      remoteDir: _dirController.text.trim().isEmpty
          ? '/hiker'
          : _dirController.text.trim(),
      autoSyncOnStartup: _autoSync,
    );
    await SyncManager.instance.saveWebDavConfig(cfg);
  }

  Future<void> _testWebDav() async {
    setState(() => _isTestingConnection = true);
    final cfg = WebDavConfig(
      url: _urlController.text.trim(),
      username: _userController.text.trim(),
      password: _passController.text.trim(),
      remoteDir: _dirController.text.trim(),
    );

    final ok = await WebDavSyncService.instance.testConnection(cfg);
    setState(() => _isTestingConnection = false);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok ? 'WebDAV 服务连接测试成功' : 'WebDAV 连接失败，请检查参数与密码'),
          backgroundColor: ok ? Colors.green : Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isTv = DeviceProfile.isTv(context);
    final theme = Theme.of(context);
    final auth = CloudAuthService.instance;

    return Scaffold(
      appBar: AppBar(
        title: const Text('多端同步与端云协同'),
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.symmetric(
          horizontal: isTv ? 32 : 16,
          vertical: 16,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. 云端通行证与资源协同卡片
            _buildCloudAuthCard(theme, auth),
            const SizedBox(height: 16),

            // 2. 架构分工示意卡片
            _buildArchitectureNotice(theme),
            const SizedBox(height: 20),

            // 3. WebDAV 私有云时光机配置 (大体积分流存储)
            _buildWebDavSection(theme, auth),
            const SizedBox(height: 24),

            // 4. 局域网极速互传控制 (家庭 TV 专用)
            _buildLanSection(theme),
            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }

  Widget _buildCloudAuthCard(ThemeData theme, CloudAuthService auth) {
    final isLoggedIn = auth.isLoggedIn;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceVariant.withOpacity(0.35),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isLoggedIn
              ? Colors.green.withOpacity(0.3)
              : theme.dividerColor.withOpacity(0.12),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isLoggedIn ? Icons.verified_user_rounded : Icons.cloud_outlined,
                color: isLoggedIn ? Colors.green : theme.colorScheme.primary,
                size: 26,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  isLoggedIn
                      ? '已连接云端账号：${auth.username}'
                      : '未连接云端账号 (可快速登录)',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              if (isLoggedIn)
                TextButton(
                  onPressed: () => auth.logout(),
                  child: const Text('退出登录', style: TextStyle(color: Colors.red)),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (isLoggedIn) ...[
            Text(
              '当前设备已获得云端身份认证，WebDAV 凭证支持双向自动流转，跨端秒级播放接力已激活。',
              style: TextStyle(
                fontSize: 13,
                color: theme.textTheme.bodySmall?.color?.withOpacity(0.8),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.cloud_download_outlined, size: 16),
                  label: const Text('从云端恢复 WebDAV 凭据'),
                  onPressed: () async {
                    final ok = await auth.pullWebDavConfigFromCloud();
                    if (ok) {
                      _loadConfig();
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已从云端拉取并装配 WebDAV 配置')),
                        );
                      }
                    } else {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('云端暂未保存该账号的 WebDAV 凭据')),
                        );
                      }
                    }
                  },
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.cloud_upload_outlined, size: 16),
                  label: const Text('备份凭据到云端'),
                  onPressed: () async {
                    final cfg = WebDavConfig(
                      url: _urlController.text.trim(),
                      username: _userController.text.trim(),
                      password: _passController.text.trim(),
                      remoteDir: _dirController.text.trim(),
                    );
                    final ok = await auth.pushWebDavConfigToCloud(cfg);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(ok ? 'WebDAV 凭据已成功安全备份至云端' : '云端同步失败'),
                        ),
                      );
                    }
                  },
                ),
              ],
            ),
          ] else ...[
            Text(
              '登录云端账号后，系统将自动下发您预留的 WebDAV 凭据并打通跨端秒级播放接力。',
              style: TextStyle(
                fontSize: 13,
                color: theme.textTheme.bodySmall?.color?.withOpacity(0.75),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _cloudUserCtrl,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: '账号/用户名',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _cloudPassCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: '密码',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _isCloudLoggingIn
                      ? null
                      : () async {
                          final u = _cloudUserCtrl.text.trim();
                          final p = _cloudPassCtrl.text.trim();
                          if (u.isEmpty || p.isEmpty) return;

                          setState(() => _isCloudLoggingIn = true);
                          final ok = await auth.login(username: u, password: p);
                          setState(() => _isCloudLoggingIn = false);

                          if (ok) {
                            _loadConfig();
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('云端通行证登录成功')),
                              );
                            }
                          } else {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('登录失败，请核对云端账号与密码'),
                                  backgroundColor: Colors.red,
                                ),
                              );
                            }
                          }
                        },
                  child: _isCloudLoggingIn
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('连接'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildArchitectureNotice(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.blue.withOpacity(0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.blue.withOpacity(0.2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.tips_and_updates_outlined, color: Colors.blue, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '端云协同与分流原则',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.blue,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '• 云端资源（用在刀刃）：承载身份鉴权、WebDAV 凭据中继与跨设备毫秒级播放接力指针（微量高频）。\n'
                  '• 私有 WebDAV（大体积分流）：海量规则快照与完整历史足迹自动卸载至您的私有网盘，零挤占公网带宽，完全保障隐私。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: theme.textTheme.bodyMedium?.color?.withOpacity(0.85),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWebDavSection(ThemeData theme, CloudAuthService auth) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'WebDAV 私有云时光机 (大体积分流存储)',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        Text(
          '支持坚果云、自建 Nextcloud、群晖/威联通 NAS 或 AList 挂载的个人云盘。',
          style: TextStyle(fontSize: 13, color: theme.hintColor),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _urlController,
          decoration: const InputDecoration(
            labelText: 'WebDAV 服务器地址',
            hintText: 'https://dav.jianguoyun.com/dav/',
            border: OutlineInputBorder(),
          ),
          onChanged: (_) => _saveConfig(),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _userController,
                decoration: const InputDecoration(
                  labelText: '用户名/账号',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => _saveConfig(),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _passController,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: '密码/应用密码',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => _saveConfig(),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _dirController,
          decoration: const InputDecoration(
            labelText: '远端存储目录',
            hintText: '/deepcloud',
            border: OutlineInputBorder(),
          ),
          onChanged: (_) => _saveConfig(),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          title: const Text('启动应用时静默自动从 WebDAV 拉取'),
          subtitle: const Text('保持本地与私有云规则库最新状态'),
          value: _autoSync,
          onChanged: (val) {
            setState(() => _autoSync = val);
            _saveConfig();
          },
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton.icon(
              icon: _isTestingConnection
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.network_check_rounded),
              label: const Text('测试连接'),
              onPressed: _isTestingConnection ? null : _testWebDav,
            ),
            FilledButton.icon(
              icon: const Icon(Icons.upload_rounded),
              label: const Text('推送快照至 WebDAV'),
              onPressed: () async {
                await _saveConfig();
                final res = await SyncManager.instance.pushToWebDav();
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(res.message),
                      backgroundColor: res.success ? Colors.green : Colors.red,
                    ),
                  );
                }
              },
            ),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.download_rounded),
              label: const Text('从 WebDAV 恢复'),
              onPressed: () async {
                await _saveConfig();
                final res = await SyncManager.instance.pullFromWebDav();
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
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
    );
  }

  Widget _buildLanSection(ThemeData theme) {
    final isListening = _lanServerAddress != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 32),
        const Text(
          '局域网极速互传 (家庭 TV 专用)',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        Text(
          '在电视端开启接收模式，使用手机或电脑免密直接投送整套规则与足迹。',
          style: TextStyle(fontSize: 13, color: theme.hintColor),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceVariant.withOpacity(0.35),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    isListening
                        ? '接收服务运行中: $_lanServerAddress'
                        : '电视接收模式 (已停止)',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: isListening ? Colors.green : null,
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
                                  content: Text(
                                    '收到局域网同步数据: ${result.ruleCount} 个规则已合并',
                                  ),
                                  backgroundColor: Colors.green,
                                ),
                              );
                            }
                          },
                        );
                        setState(() => _lanServerAddress = addr);
                      }
                    },
                    child: Text(isListening ? '关闭服务' : '开启接收模式'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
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
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(
                    onPressed: () async {
                      final target = _targetLanController.text.trim();
                      if (target.isEmpty) return;

                      final res =
                          await SyncManager.instance.sendToLanDevice(target);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(res.message),
                            backgroundColor:
                                res.success ? Colors.green : Colors.red,
                          ),
                        );
                      }
                    },
                    child: const Text('直接推送'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
