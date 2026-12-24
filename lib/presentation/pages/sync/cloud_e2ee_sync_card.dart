import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/sync/cloud_sync_doc_service.dart';
import '../../theme/deep_ui_primitives.dart';
import '../../theme/deep_ui_tokens.dart';

/// 「隐私与历史云端加密同步」开关与自定义密钥管理卡片（默认关闭，仅输一次）
class CloudE2eeSyncCard extends StatefulWidget {
  final String? userIdOverride;
  final E2eeKvReader? kvReadOverride;
  final E2eeKvWriter? kvWriteOverride;
  final VoidCallback? onChanged;

  const CloudE2eeSyncCard({
    super.key,
    this.userIdOverride,
    this.kvReadOverride,
    this.kvWriteOverride,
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

  Future<void> _handleToggle(bool nextValue) async {
    final uid = _uid;
    if (uid.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先登录云端账号后再开启加密同步')),
      );
      return;
    }
    if (nextValue) {
      final ok = await _showEnablePassphraseDialog(uid);
      if (ok) {
        await _refresh();
        widget.onChanged?.call();
      }
      return;
    }
    await _showDisableDialog(uid);
  }

  Future<bool> _showEnablePassphraseDialog(String uid) async {
    final controller = TextEditingController();
    String? errorText;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('设置同步加密密钥'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '网盘凭据与最近 200 条历史会在本机 AES-256-GCM 加密后同步。密钥仅本机保存、只需输入一次；忘记后云端密文无法找回。',
                style: TextStyle(fontSize: 12.5, height: 1.45),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                obscureText: true,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: '自定义同步密钥（至少 8 位）',
                  errorText: errorText,
                  suffixIcon: IconButton(
                    tooltip: '生成随机密钥',
                    icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                    onPressed: () async {
                      final gen = E2eeSyncKeyService.generateRandomPassphrase();
                      controller.text = gen;
                      await Clipboard.setData(ClipboardData(text: gen));
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(content: Text('已生成随机密钥并复制到剪贴板，请妥善保存')),
                        );
                      }
                      setDialogState(() => errorText = null);
                    },
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                final text = controller.text.trim();
                if (text.length < E2eeSyncKeyService.minPassphraseLength) {
                  setDialogState(() => errorText = '密钥长度至少 ${E2eeSyncKeyService.minPassphraseLength} 位');
                  return;
                }
                await E2eeSyncKeyService.instance.enableWithNewPassphrase(
                  uid,
                  passphrase: text,
                  kvWriteOverride: widget.kvWriteOverride,
                );
                if (ctx.mounted) Navigator.of(ctx).pop(true);
              },
              child: const Text('确认开启'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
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
      await CloudSyncDocVault.clearAllEncryptedDocs(uid: uid, kvWriteOverride: widget.kvWriteOverride);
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
