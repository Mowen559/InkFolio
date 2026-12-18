import 'package:flutter/material.dart';
import '../../../core/together/together_room_service.dart';

/// Compact invite, room status, guest actions, and inline chat composer.
class TogetherLiveChatInputBar extends StatelessWidget {
  final TogetherRoomService service;
  final TextEditingController controller;
  final double width;
  final bool isSending;
  final bool showGuestControls;
  final bool showMessageComposer;
  final VoidCallback? onOpenInvite;
  final ValueChanged<String> onSubmit;
  final VoidCallback onCollapse;
  final Color foregroundColor;
  final Color mutedColor;
  final Color accentColor;
  final Color pillFill;
  final Color pillBorder;

  const TogetherLiveChatInputBar({
    super.key,
    required this.service,
    required this.controller,
    required this.width,
    required this.isSending,
    required this.showGuestControls,
    this.showMessageComposer = true,
    required this.onOpenInvite,
    required this.onSubmit,
    required this.onCollapse,
    required this.foregroundColor,
    required this.mutedColor,
    required this.accentColor,
    required this.pillFill,
    required this.pillBorder,
  });

  @override
  Widget build(BuildContext context) {
    final room = service.currentRoom;
    final reportedMembers = room?.memberCount ?? 0;
    final memberCount = reportedMembers > 0 ? reportedMembers : 1;
    final memberLimit = room?.maxMembers ?? 4;
    final isHost = service.isHost;
    final showInvite = isHost && onOpenInvite != null;
    final showGuestActions = !isHost && showGuestControls;
    final showQuickReaction = width >= 260;

    return Row(
      key: const ValueKey('together_live_chat_input_bar'),
      children: [
        if (showInvite) ...[
          _buildIconAction(
            key: const ValueKey('together_live_invite_plus_btn'),
            icon: Icons.add_rounded,
            tooltip: '邀请好友',
            onTap: onOpenInvite!,
            color: accentColor,
          ),
          const SizedBox(width: 3),
        ],
        if (showGuestActions) ...[
          _buildIconAction(
            key: const ValueKey('together_live_follow_toggle_btn'),
            icon: service.followHost
                ? Icons.pause_rounded
                : Icons.play_arrow_rounded,
            tooltip: service.followHost ? '暂停跟播' : '恢复跟播',
            onTap: () => service.setFollowHost(!service.followHost),
            color: accentColor,
          ),
          const SizedBox(width: 2),
          _buildIconAction(
            key: const ValueKey('together_live_leave_room_btn'),
            icon: Icons.logout_rounded,
            tooltip: '退出房间',
            onTap: () => service.leaveRoom(),
            color: mutedColor,
          ),
          const SizedBox(width: 3),
        ],
        _buildMemberCount(memberCount, memberLimit),
        const SizedBox(width: 4),
        if (showQuickReaction) ...[
          _buildReaction(),
          const SizedBox(width: 4),
        ],
        if (showMessageComposer) ...[
          Expanded(child: _buildMessageField()),
          const SizedBox(width: 4),
          _buildSendButton(),
        ],
        const SizedBox(width: 3),
        _buildCollapseButton(),
      ],
    );
  }

  Widget _buildIconAction({
    required Key key,
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    required Color color,
  }) =>
      InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Tooltip(
          message: tooltip,
          child: Container(
            width: 24,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: pillFill,
              shape: BoxShape.circle,
              border: Border.all(color: pillBorder),
            ),
            child: Icon(icon, size: 13.5, color: color),
          ),
        ),
      );

  Widget _buildMemberCount(int memberCount, int memberLimit) => Tooltip(
        message: '房间成员 $memberCount/$memberLimit',
        child: Container(
          key: const ValueKey('together_live_member_count'),
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: pillFill,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: pillBorder),
          ),
          child: Text(
            '$memberCount/$memberLimit',
            style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                color: foregroundColor),
          ),
        ),
      );

  Widget _buildReaction() => InkWell(
        onTap: () => onSubmit('666'),
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 7),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: pillFill,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: pillBorder),
          ),
          child: Text('666',
              style: TextStyle(
                  fontSize: 10,
                  color: foregroundColor,
                  fontWeight: FontWeight.w600)),
        ),
      );

  Widget _buildMessageField() => SizedBox(
        height: 28,
        child: TextField(
          key: const ValueKey('together_live_chat_input'),
          controller: controller,
          enabled: !isSending,
          style: TextStyle(fontSize: 11.5, color: foregroundColor),
          textInputAction: TextInputAction.send,
          maxLength: 80,
          decoration: InputDecoration(
            counterText: '',
            isDense: true,
            hintText: '说点什么...',
            hintStyle: TextStyle(fontSize: 11, color: mutedColor),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            filled: true,
            fillColor: pillFill,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(999),
              borderSide: BorderSide(color: pillBorder, width: 0.8),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(999),
              borderSide:
                  BorderSide(color: accentColor.withOpacity(0.75), width: 1),
            ),
          ),
          onSubmitted: onSubmit,
        ),
      );

  Widget _buildSendButton() => InkWell(
        key: const ValueKey('together_live_chat_send_btn'),
        onTap: isSending ? null : () => onSubmit(controller.text),
        borderRadius: BorderRadius.circular(999),
        child: Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: Colors.amber.withOpacity(isSending ? 0.48 : 0.88),
            shape: BoxShape.circle,
          ),
          child:
              const Icon(Icons.send_rounded, size: 13.5, color: Colors.black87),
        ),
      );

  Widget _buildCollapseButton() => InkWell(
        key: const ValueKey('together_live_chat_collapse_btn'),
        onTap: onCollapse,
        borderRadius: BorderRadius.circular(999),
        child: Tooltip(
          message: '收起互动',
          child: Container(
            width: 24,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: pillFill,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Icon(Icons.keyboard_arrow_down_rounded,
                size: 16, color: mutedColor),
          ),
        ),
      );
}
