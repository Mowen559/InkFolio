import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_profile_helper.dart';
import '../../../core/auth/cloud_auth_service.dart';
import 'cloud_bind_email_dialog.dart';

/// 个人资料设定弹窗：自由用户名 + 网络链接头像 + 非必填性别/年龄/QQ/个人简介
class CloudProfileEditDialog extends StatefulWidget {
  final CloudAuthService auth;
  const CloudProfileEditDialog({super.key, required this.auth});

  @override
  State<CloudProfileEditDialog> createState() => _CloudProfileEditDialogState();
}

class _CloudProfileEditDialogState extends State<CloudProfileEditDialog> {
  late final TextEditingController _userCtrl;
  late final TextEditingController _avatarCtrl;
  late final TextEditingController _ageCtrl;
  late final TextEditingController _qqCtrl;
  late final TextEditingController _bioCtrl;
  String _gender = '';
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final a = widget.auth;
    _userCtrl = TextEditingController(text: a.username ?? '');
    _avatarCtrl = TextEditingController(text: a.avatar ?? '');
    _ageCtrl = TextEditingController(text: a.age != null ? '${a.age}' : '');
    _qqCtrl = TextEditingController(text: a.qq ?? '');
    _bioCtrl = TextEditingController(text: a.bio ?? '');
    _gender = a.gender ?? '';
  }

  @override
  void dispose() {
    _userCtrl.dispose();
    _avatarCtrl.dispose();
    _ageCtrl.dispose();
    _qqCtrl.dispose();
    _bioCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final uname = _userCtrl.text.trim();
    if (uname.isEmpty) {
      setState(() => _error = '用户名不能为空');
      return;
    }
    final ageRaw = _ageCtrl.text.trim();
    int? parsedAge;
    if (ageRaw.isNotEmpty) {
      parsedAge = int.tryParse(ageRaw);
      if (parsedAge == null || parsedAge < 0 || parsedAge > 150) {
        setState(() => _error = '年龄需为 0~150 的整数');
        return;
      }
    }
    final avatarRaw = _avatarCtrl.text.trim();
    if (avatarRaw.isNotEmpty && !CloudUserProfile.isSafeAvatarUrl(avatarRaw)) {
      setState(() => _error = '头像仅支持 http:// 或 https:// 网络图片链接');
      return;
    }
    setState(() { _saving = true; _error = null; });
    final ok = await widget.auth.updateUserProfile(
      username: uname,
      avatar: avatarRaw,
      gender: _gender,
      age: parsedAge,
      qq: _qqCtrl.text.trim(),
      bio: _bioCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _error = widget.auth.lastError ?? '保存个人资料失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final avatarUrl = _avatarCtrl.text.trim();
    final validPreview = CloudUserProfile.isSafeAvatarUrl(avatarUrl);
    return AlertDialog(
      title: const Text('个人资料设定'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                    child: !validPreview
                        ? Icon(Icons.person_rounded, color: Theme.of(context).colorScheme.primary)
                        : ClipOval(
                            child: Image.network(
                              avatarUrl,
                              width: 52,
                              height: 52,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined),
                            ),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _avatarCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: '网络头像链接（选填）',
                        hintText: 'https://...',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _userCtrl,
                maxLength: 64,
                decoration: const InputDecoration(
                  labelText: '用户名（支持任意字符自由填写）',
                  counterText: '',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: _gender,
                decoration: const InputDecoration(labelText: '性别（选填）', border: OutlineInputBorder(), isDense: true),
                items: const [
                  DropdownMenuItem(value: '', child: Text('不设置')),
                  DropdownMenuItem(value: 'MALE', child: Text('男')),
                  DropdownMenuItem(value: 'FEMALE', child: Text('女')),
                  DropdownMenuItem(value: 'OTHER', child: Text('其他')),
                  DropdownMenuItem(value: 'UNKNOWN', child: Text('保密')),
                ],
                onChanged: (v) => setState(() => _gender = v ?? ''),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ageCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '年龄（选填）', border: OutlineInputBorder(), isDense: true),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _qqCtrl,
                      keyboardType: TextInputType.number,
                      maxLength: 15,
                      decoration: const InputDecoration(
                        labelText: 'QQ 号（选填）', counterText: '', border: OutlineInputBorder(), isDense: true),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _bioCtrl,
                maxLength: 200,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: '个人简介 / 个性签名（选填）',
                  hintText: '留下一段个人简介...',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '安全邮箱（选填）：${widget.auth.email ?? "未绑定"}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      await showDialog<bool>(
                        context: context,
                        builder: (_) => CloudBindEmailDialog(currentEmail: widget.auth.email),
                      );
                      if (mounted) setState(() {});
                    },
                    child: Text((widget.auth.email?.isNotEmpty ?? false) ? '换绑' : '绑定'),
                  ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 6),
                Text(_error!, style: const TextStyle(fontSize: 12, color: Colors.red)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.of(context).pop(false), child: const Text('取消')),
        FilledButton(onPressed: _saving ? null : _submit, child: Text(_saving ? '保存中...' : '保存资料')),
      ],
    );
  }
}

/// 个人中心「个人资料设定」卡片入口
class CloudProfileActionTile extends StatelessWidget {
  final CloudAuthService auth;
  const CloudProfileActionTile({super.key, required this.auth});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bio = auth.bio?.trim();
    return Material(
      color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: theme.dividerColor.withOpacity(0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          final ok = await showDialog<bool>(context: context, builder: (_) => CloudProfileEditDialog(auth: auth));
          if (ok == true && context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('个人资料已保存')));
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(Icons.manage_accounts_outlined, size: 19, color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('个人资料设定', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                    Text(
                      (bio != null && bio.isNotEmpty) ? bio : '设置头像链接、用户名、性别、年龄、QQ 号与个人简介',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 18, color: theme.hintColor),
            ],
          ),
        ),
      ),
    );
  }
}
