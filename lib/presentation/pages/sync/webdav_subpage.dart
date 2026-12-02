import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/sync/sync_manager.dart';
import '../../../core/sync/sync_models.dart';
import '../../../core/sync/webdav_sync_service.dart';
import 'webdav_sync_policy_card.dart';

/// WebDAV 私有云时光机设置子页面（单列舒展表单 + 保存即校验有效性）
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
  bool _autoPush = true;
  bool _wifiOnly = true;
  bool _allowSelfSignedCert = false;
  int _syncIntervalMinutes = 15;
  int _snapshotIntervalHours = 24;
  bool _obscurePassword = true;
  bool _isSavingAndTesting = false;
  bool _isSyncing = false;
  String? _statusMessage;
  bool _statusSuccess = false;
  String _lastSyncedSignature = '';

  @override
  void initState() {
    super.initState();
    _loadConfig();
    SyncManager.instance.addListener(_onSyncManagerChanged);
  }

  @override
  void dispose() {
    SyncManager.instance.removeListener(_onSyncManagerChanged);
    _urlController.dispose();
    _userController.dispose();
    _passController.dispose();
    _dirController.dispose();
    super.dispose();
  }

  String _signatureOf(WebDavConfig cfg) =>
      '${cfg.url}|${cfg.username}|${cfg.password}|${cfg.remoteDir}|${cfg.autoSyncOnStartup}|${cfg.autoPushEnabled}|${cfg.wifiOnly}|${cfg.allowSelfSignedCert}|${cfg.syncIntervalMinutes}|${cfg.snapshotIntervalHours}';

  void _applyConfigToFields(WebDavConfig cfg) {
    _lastSyncedSignature = _signatureOf(cfg);
    _urlController.text = cfg.url;
    _userController.text = cfg.username;
    _passController.text = cfg.password;
    _dirController.text =
        (cfg.remoteDir.isEmpty || cfg.remoteDir == '/hiker') ? '/deepcloud' : cfg.remoteDir;
    _autoSync = cfg.autoSyncOnStartup;
    _autoPush = cfg.autoPushEnabled;
    _wifiOnly = cfg.wifiOnly;
    _allowSelfSignedCert = cfg.allowSelfSignedCert;
    _syncIntervalMinutes = cfg.syncIntervalMinutes;
    _snapshotIntervalHours = cfg.snapshotIntervalHours;
  }

  void _loadConfig() {
    _applyConfigToFields(SyncManager.instance.webDavConfig);
  }

  void _onSyncManagerChanged() {
    if (!mounted) return;
    final cfg = SyncManager.instance.webDavConfig;
    if (_signatureOf(cfg) == _lastSyncedSignature) return;
    setState(() {
      _applyConfigToFields(cfg);
    });
  }

  WebDavConfig _buildCurrentConfig() {
    return WebDavConfig(
      url: _urlController.text.trim(),
      username: _userController.text.trim(),
      password: _passController.text.trim(),
      remoteDir: _dirController.text.trim(),
      autoSyncOnStartup: _autoSync,
      autoPushEnabled: _autoPush,
      wifiOnly: _wifiOnly,
      allowSelfSignedCert: _allowSelfSignedCert,
      syncIntervalMinutes: _syncIntervalMinutes,
      snapshotIntervalHours: _snapshotIntervalHours,
    );
  }

  Future<WebDavConfig> _persistConfig() async {
    final cfg = _buildCurrentConfig();
    _lastSyncedSignature = _signatureOf(cfg);
    await SyncManager.instance.saveWebDavConfig(cfg);
    return cfg;
  }

  Future<void> _saveAndVerifyWebDav() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _isSavingAndTesting = true;
      _statusMessage = null;
    });

    final cfg = await _persistConfig();
    final res = await WebDavSyncService.instance.testConnectionDetailed(cfg);

    if (!mounted) return;
    final msg = res.success
        ? '配置已保存 · ${res.message}'
        : '配置已保存，但连接验证未通过：${res.message}';
    setState(() {
      _isSavingAndTesting = false;
      _statusSuccess = res.success;
      _statusMessage = msg;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: res.success ? Colors.green : Colors.orange.shade800,
        duration: const Duration(seconds: 4),
      ),
    );
  }

  Future<void> _handlePushBackup() async {
    FocusScope.of(context).unfocus();
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _isSyncing = true;
      _statusMessage = null;
    });
    await _persistConfig();
    // 显式点击「推送快照」执行全量快照上传，确保全部本地规则/历史/收藏均可靠落盘远端
    final res = await SyncManager.instance.pushToWebDav(forceFull: true);
    if (!mounted) return;
    setState(() {
      _isSyncing = false;
      _statusSuccess = res.success;
      _statusMessage = res.message;
    });
    messenger.showSnackBar(
      SnackBar(
        content: Text(res.message),
        backgroundColor: res.success ? Colors.green : Colors.red,
        duration: const Duration(seconds: 5),
      ),
    );
  }

  Future<void> _handlePullBackup({bool forceFull = true}) async {
    FocusScope.of(context).unfocus();
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _isSyncing = true;
      _statusMessage = null;
    });
    await _persistConfig();
    final res = await SyncManager.instance.pullFromWebDav(forceFull: forceFull);
    if (!mounted) return;
    setState(() {
      _isSyncing = false;
      _statusSuccess = res.success;
      _statusMessage = res.message;
    });
    if (res.cloudDeleted) {
      await _showCloudDeletedDialog(res.message);
      return;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(res.message),
        backgroundColor: res.success ? Colors.green : Colors.red,
        duration: const Duration(seconds: 5),
      ),
    );
  }

  Future<void> _handleIncrementalSync() async {
    FocusScope.of(context).unfocus();
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _isSyncing = true;
      _statusMessage = null;
    });
    await _persistConfig();
    final pullRes = await SyncManager.instance.pullFromWebDav(forceFull: false);
    if (!mounted) return;
    if (pullRes.cloudDeleted) {
      setState(() {
        _isSyncing = false;
        _statusSuccess = false;
        _statusMessage = pullRes.message;
      });
      await _showCloudDeletedDialog(pullRes.message);
      return;
    }
    final pushRes = await SyncManager.instance.pushToWebDav(forceFull: false);
    if (!mounted) return;
    final ok = pullRes.success && pushRes.success;
    final msg = !pullRes.success ? pullRes.message : (pushRes.skipped ? pullRes.message : pushRes.message);
    setState(() {
      _isSyncing = false;
      _statusSuccess = ok;
      _statusMessage = msg;
    });
    messenger.showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: ok ? Colors.green : Colors.red, duration: const Duration(seconds: 4)),
    );
  }

  Future<void> _handleResetSyncState() async {
    await SyncManager.instance.resetSyncState();
    if (!mounted) return;
    setState(() {
      _statusSuccess = true;
      _statusMessage = '已重置同步游标（本地规则与历史均完整保留）';
    });
  }

  Future<void> _showCloudDeletedDialog(String detail) =>
      WebDavSyncPolicySection.showCloudDeletedDialog(
        context,
        detail: detail,
        onReuploadSnapshot: _handlePushBackup,
        onResetSyncState: _handleResetSyncState,
      );

  Future<void> _handleRefreshFromCloud() async {
    FocusScope.of(context).unfocus();
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) {
      setState(() {
        _statusSuccess = false;
        _statusMessage = '请先登录云端通行证后再从云端同步 WebDAV 配置';
      });
      return;
    }
    setState(() {
      _isSyncing = true;
      _statusMessage = null;
    });
    final ok = await auth.pullWebDavConfigFromCloud();
    if (!mounted) return;
    final msg = auth.lastWebDavSyncStatus ?? (ok ? '已从云端拉取 WebDAV 配置' : '未能从云端获取 WebDAV 配置');
    setState(() {
      _isSyncing = false;
      _statusSuccess = ok;
      _statusMessage = msg;
      if (ok) _applyConfigToFields(SyncManager.instance.webDavConfig);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final busy = _isSavingAndTesting || _isSyncing;

    return Scaffold(
      appBar: AppBar(
        title: const Text('WebDAV 私有云时光机'),
        actions: [
          if (CloudAuthService.instance.isLoggedIn)
            IconButton(
              tooltip: '从云端同步 WebDAV 配置',
              icon: const Icon(Icons.cloud_download_outlined),
              onPressed: busy ? null : _handleRefreshFromCloud,
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.cloud_sync_outlined, color: theme.colorScheme.primary, size: 26),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text(
                            '私有云端配置',
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '支持坚果云、自建 Nextcloud、群晖/威联通 NAS 或 AList。保存时会自动验证连通性并持久记录配置。',
                      style: TextStyle(fontSize: 13, color: theme.hintColor, height: 1.4),
                    ),
                    const SizedBox(height: 20),
                    // 1. 服务器地址独占一行
                    TextField(
                      controller: _urlController,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'WebDAV 服务器地址',
                        hintText: 'https://dav.jianguoyun.com/dav/',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.link_rounded),
                      ),
                    ),
                    const SizedBox(height: 16),
                    // 2. 账号独占一行
                    TextField(
                      controller: _userController,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: '用户名 / 账号',
                        hintText: '例如坚果云注册邮箱',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.person_outline_rounded),
                      ),
                    ),
                    const SizedBox(height: 16),
                    // 3. 密码独占一行（带明文/密文切换）
                    TextField(
                      controller: _passController,
                      obscureText: _obscurePassword,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: '密码 / 第三方应用密码',
                        hintText: '坚果云请填写专门生成的应用密码',
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                        suffixIcon: IconButton(
                          tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                          icon: Icon(
                            _obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                          ),
                          onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    // 4. 远端存储目录独占一行
                    TextField(
                      controller: _dirController,
                      textInputAction: TextInputAction.done,
                      decoration: const InputDecoration(
                        labelText: '远端存储目录',
                        hintText: '/deepcloud (若地址已包含目录可留空)',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.folder_outlined),
                      ),
                    ),
                    const SizedBox(height: 12),
                    WebDavSyncPolicySection(
                      busy: busy,
                      autoSyncOnStartup: _autoSync,
                      autoPushEnabled: _autoPush,
                      wifiOnly: _wifiOnly,
                      allowSelfSignedCert: _allowSelfSignedCert,
                      syncIntervalMinutes: _syncIntervalMinutes,
                      snapshotIntervalHours: _snapshotIntervalHours,
                      showCloudDeletedBanner: SyncManager.instance.syncState.isCloudDeleted ||
                          (SyncManager.instance.lastSyncResult?.cloudDeleted ?? false),
                      onAutoSyncChanged: (val) {
                        setState(() => _autoSync = val);
                        _persistConfig();
                      },
                      onAutoPushChanged: (val) {
                        setState(() => _autoPush = val);
                        _persistConfig();
                      },
                      onWifiOnlyChanged: (val) {
                        setState(() => _wifiOnly = val);
                        _persistConfig();
                      },
                      onAllowSelfSignedCertChanged: (val) {
                        setState(() => _allowSelfSignedCert = val);
                        _persistConfig();
                      },
                      onSyncIntervalChanged: (val) {
                        setState(() => _syncIntervalMinutes = val);
                        _persistConfig();
                      },
                      onSnapshotIntervalChanged: (val) {
                        setState(() => _snapshotIntervalHours = val);
                        _persistConfig();
                      },
                      onReuploadSnapshot: _handlePushBackup,
                      onResetSyncState: _handleResetSyncState,
                    ),
                    const SizedBox(height: 12),
                    if (_statusMessage != null) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: (_statusSuccess ? Colors.green : Colors.red).withOpacity(0.1),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: (_statusSuccess ? Colors.green : Colors.red).withOpacity(0.35),
                          ),
                        ),
                        child: Text(
                          _statusMessage!,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: _statusSuccess ? Colors.green.shade800 : Colors.red.shade800,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    // 主操作：保存并校验连接有效性
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                      ),
                      icon: _isSavingAndTesting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.save_outlined, size: 20),
                      label: Text(_isSavingAndTesting ? '正在保存并校验连接...' : '保存配置（自动验证连接）'),
                      onPressed: busy ? null : _saveAndVerifyWebDav,
                    ),
                    const SizedBox(height: 12),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                      icon: const Icon(Icons.sync_rounded, size: 18),
                      label: const Text('立即双向增量同步（省流推荐）'),
                      onPressed: busy ? null : _handleIncrementalSync,
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(44),
                            ),
                            icon: _isSyncing
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.upload_rounded, size: 18),
                            label: const Text('推送快照'),
                            onPressed: busy ? null : _handlePushBackup,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(44),
                            ),
                            icon: const Icon(Icons.download_rounded, size: 18),
                            label: const Text('拉取恢复'),
                            onPressed: busy ? null : () => _handlePullBackup(forceFull: true),
                          ),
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
