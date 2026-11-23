import 'package:flutter/material.dart';
import '../../../core/sync/sync_manager.dart';
import '../../../core/sync/sync_models.dart';
import '../../../core/sync/webdav_sync_service.dart';

/// WebDAV 私有云时光机设置子页面
class WebDavSubpage extends StatefulWidget {
  const WebDavSubpage({super.key});

  @override
  State<WebDavSubpage> createState() => _WebDavSubpageState();
}

class _WebDavSubpageState extends State<WebDavSubpage> {
  final _urlController = TextEditingController();
  final _userController = TextEditingController();
  final _passController = TextEditingController();
  final _dirController = TextEditingController();

  bool _autoSync = false;
  bool _isTestingConnection = false;
  bool _isSyncing = false;

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  @override
  void dispose() {
    _urlController.dispose();
    _userController.dispose();
    _passController.dispose();
    _dirController.dispose();
    super.dispose();
  }

  void _loadConfig() {
    final cfg = SyncManager.instance.webDavConfig;
    _urlController.text = cfg.url;
    _userController.text = cfg.username;
    _passController.text = cfg.password;
    _dirController.text =
        (cfg.remoteDir.isEmpty || cfg.remoteDir == '/hiker') ? '/deepcloud' : cfg.remoteDir;
    _autoSync = cfg.autoSyncOnStartup;
  }

  Future<void> _saveConfig() async {
    final cfg = WebDavConfig(
      url: _urlController.text.trim(),
      username: _userController.text.trim(),
      password: _passController.text.trim(),
      remoteDir: _dirController.text.trim(),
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

    final res = await WebDavSyncService.instance.testConnectionDetailed(cfg);
    setState(() => _isTestingConnection = false);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.message),
          backgroundColor: res.success ? Colors.green : Colors.red,
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('WebDAV 私有云时光机'),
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
                        Icon(Icons.cloud_sync_outlined, color: theme.colorScheme.primary, size: 26),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text(
                            '私有云端配置',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '支持坚果云、自建 Nextcloud、群晖/威联通 NAS 或 AList。已全面支持多端轻量增量合流与时光机追溯。',
                      style: TextStyle(fontSize: 13, color: theme.hintColor),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _urlController,
                      decoration: const InputDecoration(
                        labelText: 'WebDAV 服务器地址',
                        hintText: 'https://dav.jianguoyun.com/dav/',
                        border: OutlineInputBorder(),
                        isDense: true,
                        prefixIcon: Icon(Icons.link_rounded),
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
                              isDense: true,
                              prefixIcon: Icon(Icons.person_outline),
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
                              isDense: true,
                              prefixIcon: Icon(Icons.lock_outline),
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
                        hintText: '/deepcloud (若 WebDAV 地址已包含目录可留空)',
                        border: OutlineInputBorder(),
                        isDense: true,
                        prefixIcon: Icon(Icons.folder_outlined),
                      ),
                      onChanged: (_) => _saveConfig(),
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('启动应用时静默自动从 WebDAV 拉取', style: TextStyle(fontSize: 14)),
                      subtitle: const Text('保持本地与私有云规则库最新状态', style: TextStyle(fontSize: 12)),
                      value: _autoSync,
                      onChanged: (val) {
                        setState(() => _autoSync = val);
                        _saveConfig();
                      },
                    ),
                    const SizedBox(height: 16),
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
                              : const Icon(Icons.network_check_rounded, size: 18),
                          label: const Text('测试连接'),
                          onPressed: _isTestingConnection ? null : _testWebDav,
                        ),
                        FilledButton.icon(
                          icon: _isSyncing
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.upload_rounded, size: 18),
                          label: const Text('推送快照'),
                          onPressed: _isSyncing
                              ? null
                              : () async {
                                  final messenger = ScaffoldMessenger.of(context);
                                  setState(() => _isSyncing = true);
                                  await _saveConfig();
                                  final res = await SyncManager.instance.pushToWebDav();
                                  if (mounted) {
                                    setState(() => _isSyncing = false);
                                    messenger.showSnackBar(
                                      SnackBar(
                                        content: Text(res.message),
                                        backgroundColor: res.success ? Colors.green : Colors.red,
                                      ),
                                    );
                                  }
                                },
                        ),
                        FilledButton.tonalIcon(
                          icon: const Icon(Icons.download_rounded, size: 18),
                          label: const Text('拉取恢复'),
                          onPressed: _isSyncing
                              ? null
                              : () async {
                                  final messenger = ScaffoldMessenger.of(context);
                                  setState(() => _isSyncing = true);
                                  await _saveConfig();
                                  final res = await SyncManager.instance.pullFromWebDav();
                                  if (mounted) {
                                    setState(() => _isSyncing = false);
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
