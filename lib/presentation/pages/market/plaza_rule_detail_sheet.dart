import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/market/community_plaza_service.dart';
import '../../../domain/models/rule.dart';
import '../sync/cloud_auth_subpage.dart';
import 'plaza_author_profile_sheet.dart';
import 'plaza_comment_tile.dart';
import 'plaza_owner_actions.dart';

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
        child: ScaffoldMessenger(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            resizeToAvoidBottomInset: false,
            body: PlazaRuleDetailSheet(card: card, onChanged: onChanged, onOpenRule: onOpenRule),
          ),
        ),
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
  int _commentCount = 0;
  String? _nextCursorId;
  bool _loadingMoreComments = false;
  final Map<int, List<PlazaCommentItem>> _repliesByRoot = {};
  final Map<int, String?> _replyNextCursors = {};
  final Set<int> _expandedRoots = {};
  final Set<int> _loadingReplyRoots = {};
  PlazaCommentItem? _replyTarget;
  bool _loadingComments = true;
  String? _commentLoadError;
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
    _commentCount = widget.card.commentCount;
    _loadComments();
  }

  @override
  void dispose() {
    _commentCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadComments({bool append = false}) async {
    if (append) {
      if (_loadingMoreComments || _nextCursorId == null || _nextCursorId!.isEmpty) return;
      setState(() => _loadingMoreComments = true);
    } else {
      setState(() {
        _loadingComments = true;
        _commentLoadError = null;
      });
    }
    try {
      final page = await CommunityPlazaService.instance.fetchCommentsPage(
        widget.card.id,
        cursorId: append ? _nextCursorId : null,
      );
      if (mounted) {
        setState(() {
          if (append) {
            final seen = _comments.map((e) => e.id).toSet();
            _comments = [..._comments, ...page.items.where((e) => !seen.contains(e.id))];
            _commentCount = math.max(_commentCount, math.max(page.total, _comments.length));
          } else {
            _comments = page.items;
            _commentCount = math.max(page.total, _comments.length);
          }
          _nextCursorId = page.nextCursorId;
          _commentLoadError = null;
        });
      }
    } catch (e) {
      debugPrint('[PlazaRuleDetailSheet] 加载评论失败: $e');
      if (mounted && !append) {
        setState(() => _commentLoadError = e.toString().replaceFirst('Exception: ', ''));
      }
    }
    if (mounted) {
      setState(() {
        _loadingComments = false;
        _loadingMoreComments = false;
      });
    }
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

  Future<void> _handleImport() => pullAndImportPlazaRule(
        context,
        widget.card,
        unlocked: _unlocked,
        staleWarning: _staleWarning,
        setImporting: (v) { if (mounted) setState(() => _importing = v); },
        onUnlocked: () { if (mounted) setState(() => _unlocked = true); },
        onChanged: widget.onChanged,
        showMsg: _showMsg,
        onOpenRule: widget.onOpenRule,
      );

  Future<void> _openOwnerRefreshDialog() async {
    await showPlazaOwnerRefreshDialog(
      context,
      widget.card,
      onSuccess: () {
        if (!mounted) return;
        setState(() => _staleWarning = false);
        widget.onChanged();
        _showMsg('已更新有效状态，30 天提醒已消除');
      },
      onError: (msg) {
        if (mounted) _showMsg(msg, isError: true);
      },
    );
  }

  Future<void> _handleDeleteShare() async {
    await confirmAndDeletePlazaShare(
      context,
      widget.card,
      onDeleted: () {
        if (!mounted) return;
        widget.onChanged();
        Navigator.of(context).pop();
        _showMsg('已删除规则分享');
      },
      onError: (msg) {
        if (mounted) _showMsg(msg, isError: true);
      },
    );
  }

  Future<void> _submitComment() async {
    if (!CloudAuthService.instance.isLoggedIn) {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
      return;
    }
    final text = _commentCtrl.text.trim();
    if (text.isEmpty || _postingComment) return;
    setState(() => _postingComment = true);
    final parentId = _replyTarget?.id;
    final expandRootId = _replyTarget == null ? null : (_replyTarget!.rootId ?? _replyTarget!.id);
    try {
      await CommunityPlazaService.instance.publishComment(widget.card.id, widget.card.ownerUserId, text, parentId: parentId);
      _commentCtrl.clear();
      if (mounted) setState(() => _replyTarget = null);
      await _loadComments();
      if (expandRootId != null) {
        await _loadRepliesForRoot(expandRootId, forceExpand: true);
      }
      widget.onChanged();
    } catch (e) {
      if (mounted) _showMsg(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _postingComment = false);
    }
  }

  Future<void> _loadRepliesForRoot(int rootId, {bool forceExpand = false, bool append = false}) async {
    if (_loadingReplyRoots.contains(rootId)) return;
    final nextCursor = append ? _replyNextCursors[rootId] : null;
    if (append && (nextCursor == null || nextCursor.isEmpty)) return;
    setState(() {
      _loadingReplyRoots.add(rootId);
      if (forceExpand) _expandedRoots.add(rootId);
    });
    try {
      final page = await CommunityPlazaService.instance.fetchCommentRepliesPage(
        widget.card.id,
        rootId,
        cursorId: nextCursor,
      );
      if (mounted) {
        setState(() {
          if (append) {
            final existing = _repliesByRoot[rootId] ?? const <PlazaCommentItem>[];
            final seen = existing.map((e) => e.id).toSet();
            _repliesByRoot[rootId] = [...existing, ...page.items.where((e) => !seen.contains(e.id))];
          } else {
            _repliesByRoot[rootId] = page.items;
          }
          _replyNextCursors[rootId] = page.nextCursorId;
          _expandedRoots.add(rootId);
        });
      }
    } catch (e) {
      if (mounted) _showMsg(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _loadingReplyRoots.remove(rootId));
    }
  }

  void _toggleReplies(int rootId) {
    if (_expandedRoots.contains(rootId)) {
      setState(() => _expandedRoots.remove(rootId));
      return;
    }
    if (_repliesByRoot.containsKey(rootId)) {
      setState(() => _expandedRoots.add(rootId));
      return;
    }
    _loadRepliesForRoot(rootId, forceExpand: true);
  }

  void _openUserProfile(int userId, String username, String? avatar) {
    PlazaAuthorProfileSheet.show(
      context,
      userId: userId,
      initialName: username,
      initialAvatar: avatar,
      onChanged: widget.onChanged,
      onFollowSynced: (followed, followerCount) {
        if (!mounted || userId != widget.card.ownerUserId) return;
        setState(() {
          _followed = followed;
          _followerCount = followerCount;
        });
      },
      onOpenRule: widget.onOpenRule,
    );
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
              ActionChip(
                avatar: PlazaUserAvatar(avatarUrl: c.ownerAvatar, displayName: c.ownerUsername, radius: 11),
                label: Text('${c.ownerUsername} · $_followerCount 粉丝', style: const TextStyle(fontSize: 11.5)),
                onPressed: () => _openUserProfile(c.ownerUserId, c.ownerUsername, c.ownerAvatar),
              ),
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
                _followed
                    ? OutlinedButton(onPressed: _toggleFollow, child: const Text('已关注'))
                    : FilledButton.tonalIcon(
                        onPressed: _toggleFollow,
                        icon: const Icon(Icons.person_add_alt_1_rounded, size: 15),
                        label: const Text('+ 关注作者'),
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
          Text('评论 ($_commentCount)', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Expanded(
            child: _loadingComments
                ? const Center(child: CircularProgressIndicator())
                : _commentLoadError != null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('评论加载失败：$_commentLoadError',
                                textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: theme.colorScheme.error)),
                            const SizedBox(height: 6),
                            TextButton(onPressed: _loadComments, child: const Text('重试')),
                          ],
                        ),
                      )
                    : _comments.isEmpty
                        ? Center(child: Text('暂无评论，来抢占沙发', style: TextStyle(color: theme.hintColor)))
                    : ListView.separated(
                        itemCount: _comments.length + (_nextCursorId != null && _nextCursorId!.isNotEmpty ? 1 : 0),
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, idx) {
                          if (idx >= _comments.length) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Center(
                                child: TextButton(
                                  onPressed: _loadingMoreComments ? null : () => _loadComments(append: true),
                                  child: Text(_loadingMoreComments ? '加载中...' : '加载更多评论'),
                                ),
                              ),
                            );
                          }
                          final item = _comments[idx];
                          final hasMoreReplies = (_replyNextCursors[item.id] ?? '').isNotEmpty;
                          return PlazaCommentTile(
                            item: item,
                            loggedIn: loggedIn,
                            isShareOwner: isMine,
                            myUserId: myUserId,
                            replies: _repliesByRoot[item.id],
                            isExpanded: _expandedRoots.contains(item.id),
                            isLoadingReplies: _loadingReplyRoots.contains(item.id),
                            hasMoreReplies: hasMoreReplies,
                            onOpenProfile: _openUserProfile,
                            onReply: offlineOnly ? null : (target) => setState(() => _replyTarget = target),
                            onToggleReplies: () => _toggleReplies(item.id),
                            onLoadMoreReplies: hasMoreReplies
                                ? () => _loadRepliesForRoot(item.id, forceExpand: true, append: true)
                                : null,
                            onDeleteComment: (commentId) async {
                              try {
                                await CommunityPlazaService.instance.deleteComment(commentId);
                                await _loadComments();
                                if (item.id == commentId) {
                                  _repliesByRoot.remove(item.id);
                                  _replyNextCursors.remove(item.id);
                                  _expandedRoots.remove(item.id);
                                } else {
                                  await _loadRepliesForRoot(item.id, forceExpand: true);
                                }
                                widget.onChanged();
                              } catch (e) {
                                if (mounted) _showMsg(e.toString().replaceFirst('Exception: ', ''), isError: true);
                              }
                            },
                          );
                        },
                      ),
          ),
          if (!offlineOnly)
            PlazaCommentComposer(
              controller: _commentCtrl,
              replyTarget: _replyTarget,
              posting: _postingComment,
              onCancelReply: () => setState(() => _replyTarget = null),
              onSubmit: _submitComment,
            ),
        ],
      ),
    );
  }
}
