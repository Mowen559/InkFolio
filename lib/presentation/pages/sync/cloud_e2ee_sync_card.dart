import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/sync/cloud_sync_doc_service.dart';
import '../../../core/sync/secret_vault_bundle_adapter.dart';
import '../../theme/deep_ui_primitives.dart';
import '../../theme/deep_ui_tokens.dart';

/// 「隐私与历史云端加密同步」开关与自定义密钥管理卡片（默认关闭，仅输一次，支持新设备解锁）
class CloudE2eeSyncCard extends StatefulWidget {
  final String? userIdOverride;
  final E2eeKvReader? kvReadOverride;
  final E2eeKvWriter? kvWriteOverride;
  final SyncDocRequestFn? requestOverride;
  final VoidCallback? onChanged;

  const CloudE2eeSyncCard({
    super.key,
    this.userIdOverride,
    this.kvReadOverride,
    this.kvWriteOverride,
    this.requestOverride,
    this.onChanged,
  });

  @override
  State<CloudE2eeSyncCard> createState() => _CloudE2eeSyncCardState();
}

class _CloudE2eeSyncCardState extends State<CloudE2eeSyncCard> {
  bool _loading = true;
  bool _enabled = false;
  bool _hasLocalKey = false;

  String get _uid => (widget.userIdOverride ?? CloudAuthService.instance.userId ?? '').trim();

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final uid = _uid;
    if (uid.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final enabled = await E2eeSyncKeyService.instance.isEnabled(uid, kvReadOverride: widget.kvReadOverride);
    final key = await E2eeSyncKeyService.instance.loadLocalKey(uid, kvReadOverride: widget.kvReadOverride);
    if (mounted) {
      setState(() {
        _enabled = enabled;
        _hasLocalKey = key != null;
        _loading = false;
      });
    }
  }

  Future<bool> _hasRemoteVault() async {
    if (widget.requestOverride == null && !CloudAuthService.instance.isLoggedIn) {
      return false;
    }
    final req = widget.requestOverride ??
        (method, path, {data, headers}) => CloudAuthService.instance.executeAuthorizedRequest(
              method, path, data: data, extraHeaders: headers,
            );
    for (final doc in [CloudSyncDocVault.docVault, CloudSyncDocService.docHistory]) {
      try {
        final res = await req('GET', '/api/v1/media/sync/docs/$doc');
        if (res != null && (res.statusCode ?? 0) >= 200 && (res.statusCode ?? 0) < 300) {
          final data = res.data is Map ? res.data['data'] : null;
          if (data is Map && data['exists'] == true) return true;
        }
      } catch (_) {}
    }
    return false;
  }

  Future<void> _handleToggle(bool nextValue) async {
    final uid = _uid;
    if (uid.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先登录云端账号后再开启加密同步')),
      );
      return;
    }
    if (nextValue) {
      final unlockExisting = await _hasRemoteVault();
      if (!mounted) return;
      final ok = await _showEnablePassphraseDialog(uid, unlockExisting: unlockExisting);
      if (ok) {
        await _refresh();
        widget.onChanged?.call();
      }
      return;
    }
    await _showDisableDialog(uid);
  }

  Future<bool> _showEnablePassphraseDialog(String uid, {required bool unlockExisting}) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _E2eePassphraseDialog(
        uid: uid,
        unlockExisting: unlockExisting,
        requestOverride: widget.requestOverride,
        kvReadOverride: widget.kvReadOverride,
        kvWriteOverride: widget.kvWriteOverride,
      ),
    );
    return confirmed == true;
  }

  Future<void> _showDisableDialog(String uid) async {
    var purgeCloud = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('关闭隐私与历史云端同步'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('关闭后立即停止同步网盘凭据与最近历史，本地数据完整保留。', style: TextStyle(fontSize: 13)),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: purgeCloud,
                title: const Text('同时清空云端已存密文', style: TextStyle(fontSize: 13)),
                onChanged: (v) => setDialogState(() => purgeCloud = v == true),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('确认关闭')),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    await E2eeSyncKeyService.instance.disable(uid, kvWriteOverride: widget.kvWriteOverride);
    if (purgeCloud) {
      await CloudSyncDocVault.clearAllEncryptedDocs(
        uid: uid,
        requestOverride: widget.requestOverride,
        kvWriteOverride: widget.kvWriteOverride,
      );
    }
    await _refresh();
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final status = _loading
        ? '正在检查加密状态...'
        : (_enabled && _hasLocalKey)
            ? '已开启 · 端到端加密（本机已存密钥，免重复输入）'
            : '已关闭 · 历史与网盘凭据仅留本机 / WebDAV';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tokens.borderSubtle, width: 0.8),
      ),
      child: Row(
        children: [
          Icon(
            (_enabled && _hasLocalKey) ? Icons.lock_rounded : Icons.lock_open_rounded,
            size: 18,
            color: (_enabled && _hasLocalKey) ? tokens.accent : tokens.textSecondary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('隐私与历史云端加密同步', style: DeepTypography.title(tokens, size: 13)),
                const SizedBox(height: 2),
                Text(status, style: DeepTypography.caption(tokens, size: 11)),
              ],
            ),
          ),
          Switch.adaptive(
            value: _enabled && _hasLocalKey,
            onChanged: _loading ? null : _handleToggle,
          ),
        ],
      ),
    );
  }
}

/// 独立 StatefulWidget 管理 TextEditingController 生命周期，避免退场动画期间 dispose 报错
class _E2eePassphraseDialog extends StatefulWidget {
  final String uid;
  final bool unlockExisting;
  final SyncDocRequestFn? requestOverride;
  final E2eeKvReader? kvReadOverride;
  final E2eeKvWriter? kvWriteOverride;

  const _E2eePassphraseDialog({
    required this.uid,
    required this.unlockExisting,
    this.requestOverride,
    this.kvReadOverride,
    this.kvWriteOverride,
  });

  @override
  State<_E2eePassphraseDialog> createState() => _E2eePassphraseDialogState();
}

class _E2eePassphraseDialogState extends State<_E2eePassphraseDialog> {
  final TextEditingController _controller = TextEditingController();
  late bool _isUnlockMode = widget.unlockExisting;
  bool _confirmResetCloud = false;
  String? _errorText;
  bool _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    if (text.length < E2eeSyncKeyService.minPassphraseLength) {
      setState(() => _errorText = '密钥长度至少 ${E2eeSyncKeyService.minPassphraseLength} 位');
      return;
    }
    setState(() {
      _busy = true;
      _errorText = null;
    });
    try {
      if (_isUnlockMode) {
        final unlocked = await CloudSyncDocVault.pullAndDecrypt(
          uid: widget.uid,
          keyService: E2eeSyncKeyService.instance,
          passphraseForUnlock: text,
          requestOverride: widget.requestOverride,
          kvReadOverride: widget.kvReadOverride,
          kvWriteOverride: widget.kvWriteOverride,
        );
        if (unlocked.secrets != null && unlocked.secrets!.isNotEmpty) {
          await SecretVaultBundleAdapter.mergeDecryptedSecrets(unlocked.secrets!);
        }
      } else {
        if (widget.unlockExisting && !_confirmResetCloud) {
          setState(() {
            _busy = false;
            _errorText = '请先勾选确认清空云端旧密文';
          });
          return;
        }
        if (widget.unlockExisting) {
          await CloudSyncDocVault.clearAllEncryptedDocs(
            uid: widget.uid,
            requestOverride: widget.requestOverride,
            kvWriteOverride: widget.kvWriteOverride,
          );
        }
        await E2eeSyncKeyService.instance.enableWithNewPassphrase(
          widget.uid,
          passphrase: text,
          kvWriteOverride: widget.kvWriteOverride,
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } on E2eeDecryptException catch (e) {
      if (mounted) setState(() { _busy = false; _errorText = e.message; });
    } catch (e) {
      if (mounted) setState(() { _busy = false; _errorText = '解锁失败：$e'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_isUnlockMode ? '输入已有同步密钥' : '设置同步加密密钥'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _isUnlockMode
                ? '检测到云端已有加密私密金库，请输入相同的同步密钥进行解锁；本机验证通过后仅保存派生密钥，以后无需再输。'
                : '网盘凭据与最近 200 条历史会在本机 AES-256-GCM 加密后同步。密钥仅本机保存、只需输入一次；忘记后云端密文无法找回。',
            style: const TextStyle(fontSize: 12.5, height: 1.45),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            obscureText: !_isUnlockMode,
            autofocus: true,
            decoration: InputDecoration(
              labelText: _isUnlockMode ? '已有同步密钥' : '自定义同步密钥（至少 8 位）',
              errorText: _errorText,
              suffixIcon: _isUnlockMode
                  ? null
                  : IconButton(
                      tooltip: '生成随机密钥',
                      icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                      onPressed: () async {
                        final gen = E2eeSyncKeyService.generateRandomPassphrase();
                        _controller.text = gen;
                        await Clipboard.setData(ClipboardData(text: gen));
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('已生成随机密钥并复制到剪贴板，请妥善保存')),
                          );
                        }
                        if (mounted) setState(() => _errorText = null);
                      },
                    ),
            ),
          ),
          if (_isUnlockMode) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: _busy
                    ? null
                    : () => setState(() {
                          _isUnlockMode = false;
                          _confirmResetCloud = false;
                          _errorText = null;
                        }),
                child: const Text('忘记密钥？重置并重设新密钥', style: TextStyle(fontSize: 12)),
              ),
            ),
          ],
          if (!_isUnlockMode && widget.unlockExisting) ...[
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _confirmResetCloud,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text(
                '我已知晓：重设新密钥将永久删除云端旧密文（不可恢复）',
                style: TextStyle(fontSize: 12),
              ),
              onChanged: _busy ? null : (v) => setState(() {
                _confirmResetCloud = v == true;
                _errorText = null;
              }),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), child: const Text('取消')),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? '处理中...' : (_isUnlockMode ? '解锁并开启' : '确认开启')),
        ),
      ],
    );
  }
}
