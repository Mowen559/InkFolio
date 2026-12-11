import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/auth/oidc_self_service.dart';
import 'cloud_oidc_client_dialog.dart';

/// 开发者应用（单点登录 OIDC）自助申请与管理页面
class CloudDeveloperAppsPage extends StatefulWidget {
  const CloudDeveloperAppsPage({super.key});

  @override
  State<CloudDeveloperAppsPage> createState() => _CloudDeveloperAppsPageState();
}

class _CloudDeveloperAppsPageState extends State<CloudDeveloperAppsPage> {
  final _searchCtrl = TextEditingController();
  List<OidcClientInfo> _apps = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadApps();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadApps() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await OidcSelfService.instance.listMyClients(keyword: _searchCtrl.text);
      if (mounted) setState(() => _apps = list);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _snack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: isError ? Colors.red.shade700 : null),
    );
  }

  Future<void> _copy(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    _snack('已复制 $label');
  }

  Future<void> _openEditor([OidcClientInfo? existing]) async {
    final result = await showOidcClientEditorDialog(context, existing: existing);
    if (!mounted || result == null) return;
    if (result is OidcClientSecretInfo) {
      await showOidcSecretDialog(context, result);
    } else if (result == true) {
      _snack('应用配置已更新');
    }
    await _loadApps();
  }

  Future<void> _rotateSecret(OidcClientInfo app) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('轮换「${app.clientName}」的密钥？'),
        content: const Text('旧密钥会立即失效，请确保对应小程序配置能够同步更新。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('确认轮换')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final secret = await OidcSelfService.instance.rotateMySecret(app.clientId);
      if (mounted) await showOidcSecretDialog(context, secret);
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    }
  }

  Future<void> _deleteApp(OidcClientInfo app) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('确认删除「${app.clientName}」？'),
        content: const Text('删除后使用该 Client ID 的小程序将无法继续通过墨海单点登录。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await OidcSelfService.instance.deleteMyClient(app.clientId);
      _snack('已删除「${app.clientName}」');
      await _loadApps();
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final baseUrl = CloudAuthService.instance.serverBaseUrl.replaceAll(RegExp(r'/+$'), '');

    return Scaffold(
      appBar: AppBar(
        title: const Text('开发者应用（单点登录）'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh_rounded), tooltip: '刷新', onPressed: _loadApps),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('申请应用'),
              onPressed: () => _openEditor(),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildEndpointsCard(theme, baseUrl),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  decoration: const InputDecoration(
                    hintText: '搜索应用名称或 Client ID...',
                    prefixIcon: Icon(Icons.search_rounded),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _loadApps(),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: _loadApps, child: const Text('搜索')),
            ],
          ),
          const SizedBox(height: 14),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            Center(child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)))
          else if (_apps.isEmpty)
            _buildEmptyCard(theme)
          else
            ..._apps.map((app) => _buildAppCard(theme, app)),
        ],
      ),
    );
  }

  Widget _buildEndpointsCard(ThemeData theme, String baseUrl) {
    final endpoints = [
      ('Discovery', '$baseUrl/.well-known/openid-configuration'),
      ('Authorize', '$baseUrl/oauth2/authorize'),
      ('Token', '$baseUrl/oauth2/token'),
      ('UserInfo', '$baseUrl/userinfo'),
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('OIDC 接入端点速查', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(
              '已登录墨海的用户在端内打开小程序时会自动同步登录态；关闭「需要用户授权确认」即可免确认直接登录。',
              style: TextStyle(fontSize: 12, color: theme.hintColor),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: endpoints
                  .map(
                    (ep) => ActionChip(
                      avatar: const Icon(Icons.copy_rounded, size: 15),
                      label: Text('${ep.$1}: ${ep.$2}', style: const TextStyle(fontSize: 11.5)),
                      onPressed: () => _copy(ep.$2, ep.$1),
                    ),
                  )
                  .toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyCard(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
        child: Column(
          children: [
            Icon(Icons.vpn_key_outlined, size: 36, color: theme.hintColor),
            const SizedBox(height: 10),
            const Text('暂无单点登录应用', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text('点击右上角「申请应用」填写回调地址即可获得 Client ID', style: TextStyle(fontSize: 12, color: theme.hintColor)),
            const SizedBox(height: 12),
            FilledButton.icon(
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('立即申请'),
              onPressed: () => _openEditor(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAppCard(ThemeData theme, OidcClientInfo app) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(app.clientName, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                      Chip(
                        label: Text(app.clientType == 'CONFIDENTIAL' ? '机密客户端' : '公共客户端',
                            style: const TextStyle(fontSize: 11)),
                        visualDensity: VisualDensity.compact,
                      ),
                      Chip(
                        label: Text(app.requireConsent ? '需授权确认' : '免确认直登', style: const TextStyle(fontSize: 11)),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  onSelected: (action) {
                    if (action == 'edit') _openEditor(app);
                    if (action == 'rotate') _rotateSecret(app);
                    if (action == 'delete') _deleteApp(app);
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'edit', child: Text('编辑应用')),
                    if (app.clientType == 'CONFIDENTIAL')
                      const PopupMenuItem(value: 'rotate', child: Text('轮换密钥')),
                    const PopupMenuItem(value: 'delete', child: Text('删除应用')),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),
            InkWell(
              onTap: () => _copy(app.clientId, 'Client ID'),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Client ID: ', style: TextStyle(fontSize: 12, color: theme.hintColor)),
                  Flexible(
                    child: Text(app.clientId,
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 12, fontWeight: FontWeight.w500)),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.copy_rounded, size: 14, color: theme.hintColor),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '回调: ${app.redirectUris.isNotEmpty ? app.redirectUris.first : "-"}${app.redirectUris.length > 1 ? " (+${app.redirectUris.length - 1})" : ""} · Scopes: ${app.scopes.join(" ")}',
              style: TextStyle(fontSize: 12, color: theme.hintColor),
            ),
          ],
        ),
      ),
    );
  }
}
