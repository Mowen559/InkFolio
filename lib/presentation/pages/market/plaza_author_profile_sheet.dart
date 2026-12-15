import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/market/community_plaza_service.dart';
import '../../../domain/models/rule.dart';
import '../sync/cloud_auth_subpage.dart';
import 'plaza_comment_tile.dart';
import 'plaza_rule_detail_sheet.dart';

/// 用户/作者公开主页与发布分享列表抽屉
class PlazaAuthorProfileSheet extends StatefulWidget {
  final int userId;
  final String initialName;
  final String? initialAvatar;
  final VoidCallback onChanged;
  final void Function(bool followed, int followerCount)? onFollowSynced;
  final ValueChanged<HikerRule>? onOpenRule;

  const PlazaAuthorProfileSheet({
    super.key,
    required this.userId,
    required this.initialName,
    this.initialAvatar,
    required this.onChanged,
    this.onFollowSynced,
    this.onOpenRule,
  });

  static Future<void> show(
    BuildContext context, {
    required int userId,
    required String initialName,
    String? initialAvatar,
    required VoidCallback onChanged,
    void Function(bool followed, int followerCount)? onFollowSynced,
    ValueChanged<HikerRule>? onOpenRule,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.84,
        child: PlazaAuthorProfileSheet(
          userId: userId,
          initialName: initialName,
          initialAvatar: initialAvatar,
          onChanged: onChanged,
          onFollowSynced: onFollowSynced,
          onOpenRule: onOpenRule,
        ),
      ),
    );
  }

  @override
  State<PlazaAuthorProfileSheet> createState() => _PlazaAuthorProfileSheetState();
}

class _PlazaAuthorProfileSheetState extends State<PlazaAuthorProfileSheet> {
  AuthorPlazaProfile? _profile;
  bool _loading = true;
  String? _error;
  bool _followed = false;
  int _followerCount = 0;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final p = await CommunityPlazaService.instance.fetchAuthorProfile(widget.userId);
      if (!mounted) return;
      setState(() {
        _profile = p;
        _followed = p.followedByMe;
        _followerCount = p.followerCount;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _toggleFollow() async {
    if (!CloudAuthService.instance.isLoggedIn) {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
      return;
    }
    final next = !_followed;
    setState(() {
      _followed = next;
      _followerCount = (_followerCount + (next ? 1 : -1)).clamp(0, 1 << 30);
    });
    try {
      await CommunityPlazaService.instance.toggleFollow(widget.userId, next);
      widget.onFollowSynced?.call(next, _followerCount);
      widget.onChanged();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _followed = !next;
        _followerCount = (_followerCount + (next ? -1 : 1)).clamp(0, 1 << 30);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: Colors.red.shade700, content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  String? _genderLabel(String? raw) => switch (raw?.toUpperCase()) {
        'MALE' => '男',
        'FEMALE' => '女',
        'OTHER' => '其他',
        _ => null,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final auth = CloudAuthService.instance;
    final offlineOnly = auth.isOfflineOnlyMode;
    final isSelf = auth.userId != null && auth.userId == '${widget.userId}';
    final name = _profile?.authorUsername ?? widget.initialName;
    final avatar = _profile?.authorAvatar ?? widget.initialAvatar;
    final gender = _genderLabel(_profile?.gender);
    final bio = (_profile?.bio ?? '').trim();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PlazaUserAvatar(avatarUrl: avatar, displayName: name, radius: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(name, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold)),
                        ),
                        if (gender != null) ...[
                          const SizedBox(width: 6),
                          Chip(
                            label: Text(gender, style: const TextStyle(fontSize: 10.5)),
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ],
                        if (_profile?.age != null) ...[
                          const SizedBox(width: 4),
                          Chip(
                            label: Text('${_profile!.age}岁', style: const TextStyle(fontSize: 10.5)),
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      bio.isNotEmpty ? bio : '这个人很懒，暂未填写个人简介',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: theme.hintColor),
                    ),
                  ],
                ),
              ),
              if (!offlineOnly && !isSelf)
                _followed
                    ? OutlinedButton(onPressed: _toggleFollow, child: const Text('已关注'))
                    : FilledButton.icon(
                        onPressed: _toggleFollow,
                        icon: const Icon(Icons.person_add_alt_1_rounded, size: 15),
                        label: const Text('关注'),
                      ),
              IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.of(context).pop()),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            children: [
              Text('$_followerCount 粉丝', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              Text('${_profile?.followingCount ?? 0} 关注', style: const TextStyle(fontSize: 12.5)),
              Text('${_profile?.totalLikes ?? 0} 获赞', style: const TextStyle(fontSize: 12.5)),
              Text('${_profile?.rules.length ?? 0} 公开分享', style: const TextStyle(fontSize: 12.5)),
            ],
          ),
          const Divider(height: 20),
          const Text('TA 发布的公开分享', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)))
                    : (_profile?.rules.isEmpty ?? true)
                        ? Center(child: Text('暂无公开分享规则', style: TextStyle(color: theme.hintColor)))
                        : ListView.separated(
                            itemCount: _profile!.rules.length,
                            separatorBuilder: (_, __) => const Divider(height: 1),
                            itemBuilder: (_, idx) {
                              final card = _profile!.rules[idx];
                              return ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(card.title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                                subtitle: Text(
                                  '${card.summary.isNotEmpty ? '${card.summary} · ' : ''}赞 ${card.likeCount} · 评 ${card.commentCount} · 导 ${card.downloadCount}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                                ),
                                trailing: const Icon(Icons.chevron_right_rounded),
                                onTap: () => PlazaRuleDetailSheet.show(
                                  context,
                                  card,
                                  () {
                                    widget.onChanged();
                                    _loadProfile();
                                  },
                                  onOpenRule: widget.onOpenRule,
                                ),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}
