import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/market/community_plaza_service.dart';
import '../../../core/market/rule_import_service.dart';
import '../../../domain/models/rule.dart';
import '../sync/cloud_auth_subpage.dart';

/// 社区广场单条规则详情抽屉：支持 30 天未更新警示、点赞、关注作者增长粉丝量、公开/私密切换、评论与墨水导入
class PlazaRuleDetailSheet extends StatefulWidget {
  final PlazaRuleCard card;
  final VoidCallback onChanged;
  final ValueChanged<HikerRule>? onOpenRule;

  const PlazaRuleDetailSheet({
    super.key,
    required this.card,
    required this.onChanged,
    this.onOpenRule,
  });

  static Future<void> show(
    BuildContext context,
    PlazaRuleCard card,
    VoidCallback onChanged, {
    ValueChanged<HikerRule>? onOpenRule,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.86,
        child: PlazaRuleDetailSheet(card: card, onChanged: onChanged, onOpenRule: onOpenRule),
      ),
    );
  }

  @override
  State<PlazaRuleDetailSheet> createState() => _PlazaRuleDetailSheetState();
}

class _PlazaRuleDetailSheetState extends State<PlazaRuleDetailSheet> {
  final _commentCtrl = TextEditingController();
  late bool _liked;
  late int _likeCount;
  late bool _followed;
  late int _followerCount;
  late bool _unlocked;
  late bool _staleWarning;
  List<PlazaCommentItem> _comments = [];
  bool _loadingComments = true;
  bool _importing = false;
  bool _postingComment = false;

  @override
  void initState() {
    super.initState();
    _liked = widget.card.likedByMe;
    _likeCount = widget.card.likeCount;
    _followed = widget.card.followedByMe;
    _followerCount = widget.card.followerCount;
    _unlocked = widget.card.unlockedByMe;
    _staleWarning = widget.card.staleWarning;
    _loadComments();
  }

  @override
  void dispose() {
    _commentCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadComments() async {
    setState(() => _loadingComments = true);
    try {
      final list = await CommunityPlazaService.instance.fetchComments(widget.card.id);
      if (mounted) setState(() => _comments = list);
    } catch (e) {
      debugPrint('[PlazaRuleDetailSheet] 加载评论失败: $e');
    }
    if (mounted) setState(() => _loadingComments = false);
  }

  Future<void> _toggleLike() async {
    if (!CloudAuthService.instance.isLoggedIn) {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
      return;
    }
    final next = !_liked;
    setState(() {
      _liked = next;
      _likeCount = (_likeCount + (next ? 1 : -1)).clamp(0, 1 << 30);
    });
    try {
      await CommunityPlazaService.instance.toggleLike(widget.card.id, widget.card.ownerUserId, next);
      widget.onChanged();
    } catch (e) {
      if (mounted) {
        setState(() {
          _liked = !next;
          _likeCount = (_likeCount + (next ? -1 : 1)).clamp(0, 1 << 30);
        });
        _showMsg(e.toString().replaceFirst('Exception: ', ''), isError: true);
      }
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
      await CommunityPlazaService.instance.toggleFollow(widget.card.ownerUserId, next);
      widget.onChanged();
    } catch (e) {
      if (mounted) {
        setState(() {
          _followed = !next;
          _followerCount = (_followerCount + (next ? -1 : 1)).clamp(0, 1 << 30);
        });
        _showMsg(e.toString().replaceFirst('Exception: ', ''), isError: true);
      }
    }
  }

  Future<void> _handleImport() async {
    if (!CloudAuthService.instance.isLoggedIn) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
      return;
    }
    if (_staleWarning && !_unlocked) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('确认消耗 ${widget.card.totalInkCost} 墨水导入？'),
          content: Text('⚠️ 该规则已超过 ${widget.card.staleDays} 天未更新，可能存在失效问题，是否继续消耗 ${widget.card.totalInkCost} 墨水导入？'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text('${widget.card.totalInkCost} 墨水导入')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    setState(() => _importing = true);
    try {
      final pulled = await CommunityPlazaService.instance.pullPlazaRule(widget.card.id);
      final text = (pulled.contentText ?? '').trim();
      final res = await RuleImportService.instance.parseAndImport(
        text,
        useAutoGroupRecommendation: true,
        activateImported: false,
      );
      if (!mounted) return;
      setState(() => _unlocked = true);
      widget.onChanged();
      if (res.success && res.rules.isNotEmpty && widget.onOpenRule != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('导入成功「${pulled.title}」${pulled.inkCharged > 0 ? "（消耗 ${pulled.inkCharged} 墨水）" : ""}'),
            action: SnackBarAction(
              label: '立即打开',
              onPressed: () {
                if (Navigator.of(context).canPop()) Navigator.of(context).pop();
                widget.onOpenRule!(res.rules.first);
              },
            ),
          ),
        );
      } else {
        _showMsg(
          res.success
              ? '导入成功「${pulled.title}」${pulled.inkCharged > 0 ? "（消耗 ${pulled.inkCharged} 墨水）" : ""}'
              : '⚠️ ${res.message}',
          isError: !res.success,
        );
      }
    } on InkBalanceInsufficientException catch (e) {
      if (!mounted) return;
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('墨水余额不足'),
          content: Text('${e.message}\n可前往「云端通行证」每日签到领取 +5 墨水。'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('关闭')),
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
              },
              child: const Text('去签到领墨水'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) _showMsg(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _openOwnerRefreshDialog() async {
    final tokenCtrl = TextEditingController();
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('更新短口令 / 刷新有效状态'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('确认规则仍可用可重置 30 天未更新提醒；如需更换短口令请在下方粘贴新口令。', style: TextStyle(fontSize: 12.5)),
            const SizedBox(height: 10),
            TextField(
              controller: tokenCtrl,
              maxLines: 3,
              decoration: const InputDecoration(hintText: '可选：粘贴新的海阔短口令...', border: OutlineInputBorder(), isDense: true),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.of(ctx).pop('confirm'), child: const Text('确认仍有效')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop('update'), child: const Text('更新口令')),
        ],
      ),
    );
    final newToken = tokenCtrl.text.trim();
    tokenCtrl.dispose();
    if (action == null || !mounted) return;
    if (action == 'update' && newToken.isEmpty) {
      _showMsg('请输入新的短口令或点击「确认仍有效」', isError: true);
      return;
    }
    try {
      await CommunityPlazaService.instance.updateShareSettings(
        widget.card.id,
        newContentText: action == 'update' ? newToken : null,
        refreshStaleness: true,
      );
      if (!mounted) return;
      setState(() => _staleWarning = false);
      widget.onChanged();
      _showMsg(action == 'update' ? '短口令已更新并重置 30 天计时' : '已确认有效，30 天提醒已消除');
    } catch (e) {
      if (mounted) _showMsg(e.toString().replaceFirst('Exception: ', ''), isError: true);
    }
  }

  Future<void> _handleDeleteShare() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除分享「${widget.card.title}」？'),
        content: const Text('删除后分享码立即失效且不再展示在规则分享列表，确认继续？'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await CommunityPlazaService.instance.deletePlazaShare(widget.card.id);
      if (!mounted) return;
      widget.onChanged();
      Navigator.of(context).pop();
      _showMsg('已删除规则分享');
    } catch (e) {
      if (mounted) _showMsg(e.toString().replaceFirst('Exception: ', ''), isError: true);
    }
  }

  Future<void> _submitComment() async {
    if (!CloudAuthService.instance.isLoggedIn) {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
      return;
    }
    final text = _commentCtrl.text.trim();
    if (text.isEmpty || _postingComment) return;
    setState(() => _postingComment = true);
    try {
      await CommunityPlazaService.instance.publishComment(widget.card.id, widget.card.ownerUserId, text);
      _commentCtrl.clear();
      await _loadComments();
      widget.onChanged();
    } catch (e) {
      if (mounted) _showMsg(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _postingComment = false);
    }
  }

  void _showMsg(String msg, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(backgroundColor: isError ? Colors.red.shade700 : null, content: Text(msg)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = widget.card;
    final auth = CloudAuthService.instance;
    final loggedIn = auth.isLoggedIn;
    final offlineOnly = auth.isOfflineOnlyMode;
    final myUserId = auth.userId;
    final isMine = !offlineOnly &&
        (c.ownedByMe ||
            (loggedIn &&
                ((myUserId != null && myUserId == '${c.ownerUserId}') ||
                    (auth.username != null && auth.username == c.ownerUsername))));

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.of(context).viewInsets.bottom + 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(c.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold))),
              IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.of(context).pop()),
            ],
          ),
          if (c.summary.isNotEmpty)
            Text(c.summary, style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
          const SizedBox(height: 8),
          if (_staleWarning)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: theme.colorScheme.errorContainer.withOpacity(0.35),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '⚠️ 该规则已超过 ${c.staleDays} 天未更新，可能存在短口令或接口失效风险。',
                style: TextStyle(fontSize: 12, color: theme.colorScheme.error),
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Chip(label: Text('${c.ownerUsername} · $_followerCount 粉丝', style: const TextStyle(fontSize: 11.5))),
              if (!offlineOnly && isMine) ...[
                OutlinedButton.icon(
                  onPressed: _openOwnerRefreshDialog,
                  icon: const Icon(Icons.update_rounded, size: 15),
                  label: Text(_staleWarning ? '更新/续期' : '更新口令'),
                ),
                OutlinedButton.icon(
                  onPressed: _handleDeleteShare,
                  icon: const Icon(Icons.delete_outline_rounded, size: 15, color: Colors.redAccent),
                  label: const Text('删除', style: TextStyle(color: Colors.redAccent)),
                ),
              ] else if (!offlineOnly)
                OutlinedButton(
                  onPressed: _toggleFollow,
                  child: Text(_followed ? '已关注' : '+ 关注作者'),
                ),
              if (!offlineOnly)
                OutlinedButton.icon(
                  onPressed: _toggleLike,
                  icon: Icon(_liked ? Icons.thumb_up : Icons.thumb_up_outlined, size: 15),
                  label: Text('$_likeCount'),
                ),
              FilledButton.icon(
                onPressed: _importing ? null : _handleImport,
                icon: const Icon(Icons.download_rounded, size: 16),
                label: Text(
                  isMine
                      ? '本人导入'
                      : (_unlocked ? '已解锁 · 重新导入' : '${c.totalInkCost} 墨水导入'),
                ),
              ),
            ],
          ),
          const Divider(height: 20),
          Text('评论 (${_comments.length})', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Expanded(
            child: _loadingComments
                ? const Center(child: CircularProgressIndicator())
                : _comments.isEmpty
                    ? Center(child: Text('暂无评论，来抢占沙发', style: TextStyle(color: theme.hintColor)))
                    : ListView.separated(
                        itemCount: _comments.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, idx) {
                          final item = _comments[idx];
                          final displayName = (item.authorUsername ?? '').trim().isNotEmpty
                              ? item.authorUsername!.trim()
                              : '用户 #${item.authorUserId}';
                          final canDeleteComment = loggedIn && (isMine || (myUserId != null && myUserId == '${item.authorUserId}'));
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(displayName, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                            subtitle: Text(item.content, style: const TextStyle(fontSize: 12.5)),
                            trailing: canDeleteComment
                                ? IconButton(
                                    icon: const Icon(Icons.delete_outline_rounded, size: 16),
                                    tooltip: '删除评论',
                                    onPressed: () async {
                                      try {
                                        await CommunityPlazaService.instance.deleteComment(item.id);
                                        await _loadComments();
                                        widget.onChanged();
                                      } catch (e) {
                                        if (mounted) _showMsg(e.toString().replaceFirst('Exception: ', ''), isError: true);
                                      }
                                    },
                                  )
                                : null,
                          );
                        },
                      ),
          ),
          if (!offlineOnly) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _commentCtrl,
                    decoration: const InputDecoration(hintText: '发表你的使用反馈或评论...', border: OutlineInputBorder(), isDense: true),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _postingComment ? null : _submitComment,
                  child: const Text('发送'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
