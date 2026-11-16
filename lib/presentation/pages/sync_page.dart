import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/auth/cloud_auth_service.dart';
import '../../core/device/device_profile.dart';
import '../../core/market/market_service.dart';
import '../../core/sync/sync_manager.dart';
import '../../core/sync/sync_models.dart';
import '../../core/sync/webdav_sync_service.dart';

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

  final _ruleSourceCtrl = TextEditingController();
  bool _isRuleSourceLoading = false;
  bool _isTestingRuleSource = false;
  String? _ruleSourceStatus;
  int? _ruleSourceCount;

  final _cloudUserCtrl = TextEditingController();
  final _cloudPassCtrl = TextEditingController();
  final _cloudConfirmPassCtrl = TextEditingController();
  final _cloudCaptchaCtrl = TextEditingController();
  final _cloudServerCtrl = TextEditingController();

  bool _autoSync = false;
  String? _lanServerAddress;
  bool _isTestingConnection = false;
  bool _isCloudSubmitting = false;
  bool _isRegisterMode = false;
  bool _obscureCloudPassword = true;
  bool _showServerInput = false;
  CloudCaptchaPayload? _captcha;

  @override
  void initState() {
    super.initState();
    _loadConfig();
    _loadRuleSource();
    _cloudServerCtrl.text = CloudAuthService.instance.serverBaseUrl;
    CloudAuthService.instance.addListener(_onAuthUpdate);
    if (!CloudAuthService.instance.isLoggedIn) {
      _refreshCaptcha();
    }
  }

  @override
  void dispose() {
    CloudAuthService.instance.removeListener(_onAuthUpdate);
    _urlController.dispose();
    _userController.dispose();
    _passController.dispose();
    _dirController.dispose();
    _targetLanController.dispose();
    _ruleSourceCtrl.dispose();
    _cloudUserCtrl.dispose();
    _cloudPassCtrl.dispose();
    _cloudConfirmPassCtrl.dispose();
    _cloudCaptchaCtrl.dispose();
    _cloudServerCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshCaptcha() async {
    final payload = await CloudAuthService.instance.fetchCaptcha();
    if (mounted) {
      setState(() => _captcha = payload);
    }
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

  Future<void> _loadRuleSource() async {
    final url = await MarketService.instance.getSubscriptionUrl();
    if (mounted) {
      setState(() {
        _ruleSourceCtrl.text = url ?? '';
      });
    }
  }

  Future<void> _saveRuleSource() async {
    final url = _ruleSourceCtrl.text.trim();
    setState(() => _isRuleSourceLoading = true);
    await MarketService.instance.setSubscriptionUrl(url.isNotEmpty ? url : null);
    if (mounted) {
      setState(() {
        _isRuleSourceLoading = false;
        _ruleSourceStatus = url.isNotEmpty ? '规则仓库订阅源已保存' : '已清空规则源，恢复纯净沙箱状态';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(url.isNotEmpty ? '规则仓库订阅源已保存并生效' : '已清空规则仓库订阅源'),
          backgroundColor: Colors.green,
        ),
      );
    }
  }

  Future<void> _testRuleSource() async {
    final url = _ruleSourceCtrl.text.trim();
    if (url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先输入规则仓库订阅源 URL')),
      );
      return;
    }
    setState(() {
      _isTestingRuleSource = true;
      _ruleSourceStatus = null;
    });
    try {
      final rules = await MarketService.instance.fetchMarketRules(
        subscriptionUrl: url,
        forceRefresh: true,
      );
      if (mounted) {
        setState(() {
          _isTestingRuleSource = false;
          _ruleSourceCount = rules.length;
          _ruleSourceStatus = '连接成功！已检索到 ${rules.length} 条可用规则';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('订阅源连接成功，共 ${rules.length} 条规则'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isTestingRuleSource = false;
          _ruleSourceStatus = '连接失败: $e';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('订阅源连接失败: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _pasteRuleSourceFromClipboard() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final text = clip?.text?.trim();
    if (text != null && text.isNotEmpty) {
      setState(() {
        _ruleSourceCtrl.text = text;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已从剪贴板粘贴规则仓库地址')),
        );
      }
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('剪贴板中无有效文本')),
        );
      }
    }
  }

  Future<void> _clearRuleSource() async {
    _ruleSourceCtrl.clear();
    await MarketService.instance.setSubscriptionUrl(null);
    setState(() {
      _ruleSourceStatus = '已清空规则源，恢复纯净沙箱状态';
      _ruleSourceCount = null;
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已清空规则仓库订阅源')),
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
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 第一列：登录列 (云端通行证与身份认证)
                _buildCloudAuthCard(theme, auth),
                const SizedBox(height: 20),

                // 第二列：WebDAV 存储 (私有云时光机与资产备份)
                _buildWebDavSection(theme, auth),
                const SizedBox(height: 20),

                // 第三列：规则仓库添加 (GitHub / 自定义规则订阅源)
                _buildRuleSourceSection(theme),
                const SizedBox(height: 20),

                // 辅助工具：局域网极速互传控制 (家庭 TV 专用)
                _buildLanSection(theme),
                const SizedBox(height: 40),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _submitCloudAuth(CloudAuthService auth) async {
    final u = _cloudUserCtrl.text.trim();
    final p = _cloudPassCtrl.text.trim();
    if (u.isEmpty || p.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请输入云端账号和密码')),
      );
      return;
    }

    if (_isRegisterMode && p != _cloudConfirmPassCtrl.text.trim()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('两次输入的密码不一致'), backgroundColor: Colors.red),
      );
      return;
    }

    if (_showServerInput && _cloudServerCtrl.text.trim().isNotEmpty) {
      await auth.setServerBaseUrl(_cloudServerCtrl.text.trim());
    }
    if (!mounted) return;

    final captchaCode = _cloudCaptchaCtrl.text.trim();
    if (!_isRegisterMode && _captcha?.enabled == true && captchaCode.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请输入图形验证码')),
      );
      return;
    }

    setState(() => _isCloudSubmitting = true);
    final ok = _isRegisterMode
        ? await auth.register(
            username: u,
            password: p,
          )
        : await auth.login(
            username: u,
            password: p,
            captchaId: _captcha?.captchaId,
            captchaCode: captchaCode.isNotEmpty ? captchaCode : null,
          );
    if (!mounted) return;
    setState(() => _isCloudSubmitting = false);

    if (ok) {
      if (_isRegisterMode) {
        _cloudConfirmPassCtrl.clear();
        _cloudCaptchaCtrl.clear();
        setState(() => _isRegisterMode = false);
        await _refreshCaptcha();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('注册成功，请输验证码后登录')),
        );
      } else {
        _cloudPassCtrl.clear();
        _cloudConfirmPassCtrl.clear();
        _cloudCaptchaCtrl.clear();
        _loadConfig();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('云端通行证登录成功')),
        );
      }
    } else {
      if (_captcha?.enabled == true) {
        _cloudCaptchaCtrl.clear();
        _refreshCaptcha();
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(auth.lastError ?? (_isRegisterMode ? '注册失败' : '登录失败，请核对云端账号与密码')),
          backgroundColor: Colors.red,
        ),
      );
    }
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
                      : (_isRegisterMode ? '注册云端通行证' : '连接云端账号'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Container(
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: (isLoggedIn ? Colors.green : theme.colorScheme.primary).withOpacity(0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '第一列 · 登录',
                  style: TextStyle(
                    fontSize: 11,
                    color: isLoggedIn ? Colors.green : theme.colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (isLoggedIn)
                TextButton(
                  onPressed: () {
                    auth.logout();
                    _refreshCaptcha();
                  },
                  child: const Text('退出登录', style: TextStyle(color: Colors.red)),
                )
              else ...[
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  segments: const [
                    ButtonSegment<bool>(value: false, label: Text('登录')),
                    ButtonSegment<bool>(value: true, label: Text('注册')),
                  ],
                  selected: {_isRegisterMode},
                  onSelectionChanged: (sel) {
                    setState(() => _isRegisterMode = sel.first);
                    if (!sel.first) _refreshCaptcha();
                  },
                ),
                IconButton(
                  icon: Icon(
                    Icons.dns_outlined,
                    size: 18,
                    color: _showServerInput ? theme.colorScheme.primary : null,
                  ),
                  tooltip: '云端服务地址',
                  onPressed: () => setState(() => _showServerInput = !_showServerInput),
                ),
              ],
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
            Wrap(
              spacing: 8,
              runSpacing: 8,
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
              _isRegisterMode
                  ? '注册账号后将自动切换至登录页，输入验证码即可登录同步您的 WebDAV 凭据。'
                  : '登录云端账号后，系统将自动下发您预留的 WebDAV 凭据并打通跨端秒级播放接力。',
              style: TextStyle(
                fontSize: 13,
                color: theme.textTheme.bodySmall?.color?.withOpacity(0.75),
              ),
            ),
            if (_showServerInput) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _cloudServerCtrl,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: '云端服务地址 (默认 ${CloudAuthService.defaultCloudServerUrl})',
                  suffixIcon: TextButton(
                    onPressed: () async {
                      await auth.setServerBaseUrl(_cloudServerCtrl.text);
                      await _refreshCaptcha();
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('已切换服务地址: ${auth.serverBaseUrl}')),
                        );
                      }
                    },
                    child: const Text('应用'),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  ActionChip(
                    label: const Text('官方云端', style: TextStyle(fontSize: 11)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      _cloudServerCtrl.text = CloudAuthService.defaultCloudServerUrl;
                      await auth.setServerBaseUrl(CloudAuthService.defaultCloudServerUrl);
                      await _refreshCaptcha();
                    },
                  ),
                  ActionChip(
                    label: const Text('本地网关 (127.0.0.1:8080)', style: TextStyle(fontSize: 11)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      _cloudServerCtrl.text = 'http://127.0.0.1:8080';
                      await auth.setServerBaseUrl('http://127.0.0.1:8080');
                      await _refreshCaptcha();
                    },
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (ctx, constraints) {
                final isNarrow = constraints.maxWidth < 520;
                final userField = TextField(
                  controller: _cloudUserCtrl,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: '账号/用户名',
                  ),
                );
                final passField = TextField(
                  controller: _cloudPassCtrl,
                  obscureText: _obscureCloudPassword,
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: '密码',
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscureCloudPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                        size: 18,
                      ),
                      onPressed: () => setState(() => _obscureCloudPassword = !_obscureCloudPassword),
                    ),
                  ),
                );
                final confirmField = TextField(
                  controller: _cloudConfirmPassCtrl,
                  obscureText: _obscureCloudPassword,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: '确认密码',
                  ),
                );
                final submitBtn = FilledButton(
                  onPressed: _isCloudSubmitting ? null : () => _submitCloudAuth(auth),
                  child: _isCloudSubmitting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(_isRegisterMode ? '立即注册' : '登录'),
                );

                final captchaRow = (!_isRegisterMode && _captcha?.enabled == true)
                    ? Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _cloudCaptchaCtrl,
                                decoration: const InputDecoration(
                                  isDense: true,
                                  labelText: '图形验证码',
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (_captcha?.imageBytes != null)
                              InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: _refreshCaptcha,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.memory(
                                    _captcha!.imageBytes!,
                                    width: 112,
                                    height: 38,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink();

                if (isNarrow || _isRegisterMode) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      userField,
                      const SizedBox(height: 10),
                      passField,
                      if (_isRegisterMode) ...[
                        const SizedBox(height: 10),
                        confirmField,
                      ],
                      captchaRow,
                      const SizedBox(height: 12),
                      submitBtn,
                    ],
                  );
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(child: userField),
                        const SizedBox(width: 8),
                        Expanded(child: passField),
                        const SizedBox(width: 8),
                        submitBtn,
                      ],
                    ),
                    captchaRow,
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWebDavSection(ThemeData theme, CloudAuthService auth) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceVariant.withOpacity(0.35),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: theme.dividerColor.withOpacity(0.12),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.cloud_sync_outlined,
                color: theme.colorScheme.primary,
                size: 26,
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'WebDAV 存储 (私有云时光机)',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '第二列 · 存储',
                  style: TextStyle(
                    fontSize: 11,
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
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
              isDense: true,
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
              isDense: true,
            ),
            onChanged: (_) => _saveConfig(),
          ),
          const SizedBox(height: 8),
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
                    : const Icon(Icons.network_check_rounded, size: 18),
                label: const Text('测试连接'),
                onPressed: _isTestingConnection ? null : _testWebDav,
              ),
              FilledButton.icon(
                icon: const Icon(Icons.upload_rounded, size: 18),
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
                icon: const Icon(Icons.download_rounded, size: 18),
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
      ),
    );
  }

  Widget _buildRuleSourceSection(ThemeData theme) {
    final hasSource = _ruleSourceCtrl.text.trim().isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceVariant.withOpacity(0.35),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: hasSource
              ? theme.colorScheme.primary.withOpacity(0.3)
              : theme.dividerColor.withOpacity(0.12),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.alt_route_rounded,
                color: theme.colorScheme.primary,
                size: 26,
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  '规则仓库添加 (GitHub / 自定义订阅源)',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '第三列 · 规则',
                  style: TextStyle(
                    fontSize: 11,
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '遵循纯净中立与去中心化原则，客户端默认零内置任何第三方规则。您可在此配置 GitHub 仓库、jsDelivr CDN 或 Gist 发布的 rules-index.json 直链。',
            style: TextStyle(fontSize: 13, color: theme.hintColor),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _ruleSourceCtrl,
            decoration: InputDecoration(
              labelText: '规则仓库订阅源地址 (rules-index.json 直链)',
              hintText: 'https://raw.githubusercontent.com/.../rules-index.json',
              border: const OutlineInputBorder(),
              isDense: true,
              prefixIcon: const Icon(Icons.link_rounded),
              suffixIcon: _ruleSourceCtrl.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 18),
                      onPressed: () {
                        _ruleSourceCtrl.clear();
                        setState(() {});
                      },
                      tooltip: '清空输入框',
                    )
                  : null,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                icon: _isRuleSourceLoading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.save_rounded, size: 18),
                label: const Text('保存并同步'),
                onPressed: _isRuleSourceLoading ? null : _saveRuleSource,
              ),
              OutlinedButton.icon(
                icon: _isTestingRuleSource
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.speed_rounded, size: 18),
                label: const Text('测试连接'),
                onPressed: _isTestingRuleSource ? null : _testRuleSource,
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.content_paste_rounded, size: 18),
                label: const Text('从剪贴板粘贴'),
                onPressed: _pasteRuleSourceFromClipboard,
              ),
              if (hasSource)
                TextButton.icon(
                  icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Colors.redAccent),
                  label: const Text('清空源', style: TextStyle(color: Colors.redAccent)),
                  onPressed: _clearRuleSource,
                ),
            ],
          ),
          if (_ruleSourceStatus != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: (_ruleSourceCount != null && _ruleSourceCount! > 0)
                    ? Colors.green.withOpacity(0.1)
                    : theme.colorScheme.primary.withOpacity(0.08),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: (_ruleSourceCount != null && _ruleSourceCount! > 0)
                    ? Colors.green.withOpacity(0.25)
                    : theme.dividerColor.withOpacity(0.1),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    (_ruleSourceCount != null && _ruleSourceCount! > 0)
                        ? Icons.check_circle_outline_rounded
                        : Icons.info_outline_rounded,
                    size: 16,
                    color: (_ruleSourceCount != null && _ruleSourceCount! > 0)
                        ? Colors.green
                        : theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _ruleSourceStatus!,
                      style: TextStyle(
                        fontSize: 12,
                        color: (_ruleSourceCount != null && _ruleSourceCount! > 0)
                            ? Colors.green[800]
                            : theme.textTheme.bodySmall?.color,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (!hasSource) ...[
            const SizedBox(height: 12),
            Text(
              '当前状态：纯技术中立模式（未配置外部订阅源，零外联网络请求）',
              style: TextStyle(fontSize: 12, color: theme.hintColor),
            ),
          ],
        ],
      ),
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
