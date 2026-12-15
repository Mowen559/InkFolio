import 'package:flutter/material.dart';
import '../../../core/market/community_plaza_service.dart';

class PlazaUserAvatar extends StatelessWidget {
  final String? avatarUrl;
  final String displayName;
  final double radius;

  const PlazaUserAvatar({
    super.key,
    required this.avatarUrl,
    required this.displayName,
    this.radius = 16,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final url = (avatarUrl ?? '').trim();
    final isHttp = url.startsWith('http://') || url.startsWith('https://');
    final initial = displayName.trim().isNotEmpty ? displayName.trim().characters.first.toUpperCase() : 'U';

    Widget fallback() => CircleAvatar(
          radius: radius,
          backgroundColor: theme.colorScheme.primaryContainer,
          child: Text(
            initial,
            style: TextStyle(
              fontSize: (radius * 0.78).clamp(10.0, 22.0),
              fontWeight: FontWeight.w700,
              color: theme.colorScheme.onPrimaryContainer,
            ),
          ),
        );

    if (!isHttp) return fallback();
    return ClipOval(
      child: SizedBox(
        width: radius * 2,
        height: radius * 2,
        child: Image.network(
          url,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => fallback(),
        ),
      ),
    );
  }
}

String formatPlazaTime(String? raw) {
  if (raw == null || raw.trim().isEmpty) return '';
  final normalized = raw.trim().replaceFirst(' ', 'T');
  final dt = DateTime.tryParse(normalized);
  if (dt == null) return raw.trim();
  final diff = DateTime.now().difference(dt);
  if (diff.inSeconds.abs() < 60) return '刚刚';
  if (diff.inMinutes >= 1 && diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
  if (diff.inHours >= 1 && diff.inHours < 24) return '${diff.inHours}小时前';
  String two(int n) => n < 10 ? '0$n' : '$n';
  final now = DateTime.now();
  if (dt.year == now.year) {
    return '${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }
  return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
}

class PlazaCommentTile extends StatelessWidget {
  final PlazaCommentItem item;
  final bool loggedIn;
  final bool isShareOwner;
  final String? myUserId;
  final List<PlazaCommentItem>? replies;
  final bool isExpanded;
  final bool isLoadingReplies;
  final bool hasMoreReplies;
  final void Function(int userId, String username, String? avatar) onOpenProfile;
  final ValueChanged<PlazaCommentItem>? onReply;
  final VoidCallback? onToggleReplies;
  final VoidCallback? onLoadMoreReplies;
  final ValueChanged<int> onDeleteComment;

  const PlazaCommentTile({
    super.key,
    required this.item,
    required this.loggedIn,
    required this.isShareOwner,
    this.myUserId,
    this.replies,
    this.isExpanded = false,
    this.isLoadingReplies = false,
    this.hasMoreReplies = false,
    required this.onOpenProfile,
    this.onReply,
    this.onToggleReplies,
    this.onLoadMoreReplies,
    required this.onDeleteComment,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final displayName = (item.authorUsername ?? '').trim().isNotEmpty
        ? item.authorUsername!.trim()
        : '用户 #${item.authorUserId}';
    final timeStr = formatPlazaTime(item.createTime);
    final canDelete = loggedIn && (isShareOwner || (myUserId != null && myUserId == '${item.authorUserId}'));
    final loadedReplies = replies;
    final replyCount = loadedReplies != null
        ? (hasMoreReplies && item.replyCount > loadedReplies.length
            ? item.replyCount
            : loadedReplies.length)
        : item.replyCount;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => onOpenProfile(item.authorUserId, displayName, item.authorAvatar),
            child: PlazaUserAvatar(avatarUrl: item.authorAvatar, displayName: displayName, radius: 16),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: InkWell(
                        onTap: () => onOpenProfile(item.authorUserId, displayName, item.authorAvatar),
                        child: Text(
                          displayName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                    if (timeStr.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Text(timeStr, style: TextStyle(fontSize: 11, color: theme.hintColor)),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(item.content, style: const TextStyle(fontSize: 13)),
                const SizedBox(height: 4),
                Row(
                  children: [
                    if (onReply != null)
                      InkWell(
                        onTap: () => onReply!(item),
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                          child: Text('回复', style: TextStyle(fontSize: 11.5, color: theme.colorScheme.primary)),
                        ),
                      ),
                    if (replyCount > 0 && onToggleReplies != null) ...[
                      const SizedBox(width: 10),
                      InkWell(
                        onTap: isLoadingReplies ? null : onToggleReplies,
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                          child: isLoadingReplies
                              ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.5))
                              : Text(
                                  isExpanded ? '收起回复' : '展开 $replyCount 条回复',
                                  style: TextStyle(fontSize: 11.5, color: theme.hintColor, fontWeight: FontWeight.w500),
                                ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (isExpanded && loadedReplies != null && loadedReplies.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(top: 6),
                    padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.45),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final rep in loadedReplies) _buildReplyRow(context, rep),
                        if (hasMoreReplies && onLoadMoreReplies != null)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              onPressed: isLoadingReplies ? null : onLoadMoreReplies,
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 6),
                              ),
                              child: Text(isLoadingReplies ? '加载中...' : '加载更多回复', style: const TextStyle(fontSize: 11.5)),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (canDelete)
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded, size: 16),
              tooltip: '删除评论',
              visualDensity: VisualDensity.compact,
              onPressed: () => onDeleteComment(item.id),
            ),
        ],
      ),
    );
  }

  Widget _buildReplyRow(BuildContext context, PlazaCommentItem rep) {
    final theme = Theme.of(context);
    final repName = (rep.authorUsername ?? '').trim().isNotEmpty
        ? rep.authorUsername!.trim()
        : '用户 #${rep.authorUserId}';
    final repTime = formatPlazaTime(rep.createTime);
    final targetName = (rep.replyToUsername ?? '').trim();
    final canDel = loggedIn && (isShareOwner || (myUserId != null && myUserId == '${rep.authorUserId}'));

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => onOpenProfile(rep.authorUserId, repName, rep.authorAvatar),
            child: PlazaUserAvatar(avatarUrl: rep.authorAvatar, displayName: repName, radius: 11),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: InkWell(
                        onTap: () => onOpenProfile(rep.authorUserId, repName, rep.authorAvatar),
                        child: Text(repName, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                      ),
                    ),
                    if (repTime.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Text(repTime, style: TextStyle(fontSize: 10.5, color: theme.hintColor)),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text.rich(
                  TextSpan(
                    style: const TextStyle(fontSize: 12.2),
                    children: [
                      if (targetName.isNotEmpty)
                        TextSpan(
                          text: '回复 @$targetName：',
                          style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w500),
                        ),
                      TextSpan(text: rep.content),
                    ],
                  ),
                ),
                if (onReply != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: InkWell(
                      onTap: () => onReply!(rep),
                      child: Text('回复', style: TextStyle(fontSize: 11, color: theme.colorScheme.primary)),
                    ),
                  ),
              ],
            ),
          ),
          if (canDel)
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded, size: 14),
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
              onPressed: () => onDeleteComment(rep.id),
            ),
        ],
      ),
    );
  }
}

class PlazaCommentComposer extends StatelessWidget {
  final TextEditingController controller;
  final PlazaCommentItem? replyTarget;
  final bool posting;
  final VoidCallback onCancelReply;
  final VoidCallback onSubmit;

  const PlazaCommentComposer({
    super.key,
    required this.controller,
    required this.replyTarget,
    required this.posting,
    required this.onCancelReply,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final targetName = (replyTarget?.authorUsername ?? '').trim().isNotEmpty
        ? replyTarget!.authorUsername!.trim()
        : '用户 #${replyTarget?.authorUserId ?? 0}';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (replyTarget != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '正在回复 @$targetName',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: theme.colorScheme.primary, fontWeight: FontWeight.w500),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 15),
                  visualDensity: VisualDensity.compact,
                  tooltip: '取消回复',
                  onPressed: onCancelReply,
                ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                decoration: InputDecoration(
                  hintText: replyTarget != null ? '输入回复内容...' : '发表你的使用反馈或评论...',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: posting ? null : onSubmit,
              child: const Text('发送'),
            ),
          ],
        ),
      ],
    );
  }
}
