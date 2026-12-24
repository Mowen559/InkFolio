import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/together/together_models.dart';
import '../../../core/together/together_room_service.dart';
import '../../kernel/player_slot_hosts.dart';
import 'together_live_chat_window.dart';

export 'together_live_chat_bottom_composer.dart';

/// 注册「一起听 · 一起看」播放器浮层适配器（仅在 `together-room` 已安装时挂载）
void registerTogetherPlayerOverlayAdapter() {
  PlayerOverlayAdapterRegistry.instance.register(
    'together.partyOverlay',
    (_, {required overDarkVideo, required showTopStatusPill, required controlsVisible, required evalContext}) =>
        TogetherPartyOverlay(
      overDarkVideo: overDarkVideo,
      showTopStatusPill: showTopStatusPill,
      controlsVisible: controlsVisible,
    ),
    fallbackWhenProviderId: 'together-room',
    legacyActive: (_) => true,
  );
}

/// 供 `PlayerSlotBridge` 调用的房间消息发送辅助（未入房时返回 false）
Future<bool> sendTogetherChatFromSlot(String text) async {
  final svc = TogetherRoomService.instance;
  if (!svc.isInRoom || text.trim().isEmpty) return false;
  await svc.sendChat(text.trim());
  return true;
}

class _DanmakuFlight {
  final TogetherChatMessage message;
  final int lane;
  final int createdAtMs;

  const _DanmakuFlight({
    required this.message,
    required this.lane,
    required this.createdAtMs,
  });
}

/// 音视频舞台顶部房间徽章、3轨道房间聊天弹幕与快捷发弹幕入口
class TogetherPartyOverlay extends StatefulWidget {
  final bool overDarkVideo;
  final bool showTopStatusPill;
  final bool controlsVisible;

  const TogetherPartyOverlay({
    super.key,
    this.overDarkVideo = true,
    this.showTopStatusPill = true,
    this.controlsVisible = true,
  });

  @override
  State<TogetherPartyOverlay> createState() => _TogetherPartyOverlayState();
}

class _TogetherPartyOverlayState extends State<TogetherPartyOverlay> {
  final Set<String> _seenMessageIds = {};
  final List<_DanmakuFlight> _activeFlights = [];
  int _nextLane = 0;
  Timer? _gcTimer;

  @override
  void initState() {
    super.initState();
    final service = TogetherRoomService.instance;
    for (final msg in service.chatMessages) {
      _seenMessageIds.add(msg.id);
    }
    service.addListener(_onRoomUpdated);
    _gcTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _activeFlights.isEmpty) return;
      final cutoff = DateTime.now().millisecondsSinceEpoch - 6000;
      setState(() {
        _activeFlights.removeWhere((f) => f.createdAtMs < cutoff);
      });
    });
  }

  @override
  void dispose() {
    _gcTimer?.cancel();
    TogetherRoomService.instance.removeListener(_onRoomUpdated);
    super.dispose();
  }

  void _onRoomUpdated() {
    if (!mounted) return;
    final service = TogetherRoomService.instance;
    if (!service.isInRoom) {
      _seenMessageIds.clear();
      if (_activeFlights.isNotEmpty) {
        setState(() => _activeFlights.clear());
      }
      return;
    }
    final incoming = <_DanmakuFlight>[];
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    for (final msg in service.chatMessages) {
      if (msg.id.isEmpty || _seenMessageIds.contains(msg.id)) continue;
      _seenMessageIds.add(msg.id);
      if (msg.type.toUpperCase() == 'SYSTEM' ||
          service.isSelfChatMessage(msg)) {
        continue;
      }
      incoming.add(_DanmakuFlight(
        message: msg,
        lane: _nextLane % 3,
        createdAtMs: nowMs,
      ));
      _nextLane = (_nextLane + 1) % 3;
    }
    if (incoming.isNotEmpty) {
      setState(() {
        _activeFlights.addAll(incoming);
        if (_activeFlights.length > 24) {
          _activeFlights.removeRange(0, _activeFlights.length - 24);
        }
      });
    } else {
      setState(() {});
    }
  }

  Future<void> _openChatInput(BuildContext context) async {
    final controller = TextEditingController();
    final sent = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('发送房间弹幕'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 80,
          decoration: const InputDecoration(hintText: '和大家聊聊当前播放内容...'),
          onSubmitted: (_) => Navigator.of(dialogCtx).pop(true),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogCtx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(dialogCtx).pop(true), child: const Text('发送')),
        ],
      ),
    );
    if (sent == true && controller.text.trim().isNotEmpty) {
      await TogetherRoomService.instance.sendChat(controller.text.trim());
    }
    controller.dispose();
  }

  Future<void> _openInviteSheet(BuildContext context) async {
    final service = TogetherRoomService.instance;
    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('邀请好友一起看'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '当前房间：${service.currentRoom?.roomName ?? ''}\n可将房间发布到「共享列表」让其他用户直接点进，或复制邀请口令发给好友。',
              style: TextStyle(fontSize: 12.5, color: Theme.of(dialogCtx).hintColor),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              icon: Icon(service.isCurrentRoomShared ? Icons.visibility_off_outlined : Icons.public_rounded, size: 18),
              label: Text(service.isCurrentRoomShared ? '取消列表共享' : '发布到共享列表（邀请加入）'),
              onPressed: () async {
                final ok = service.isCurrentRoomShared
                    ? await service.revokeRoomShare()
                    : await service.publishRoomShare();
                if (!context.mounted) return;
                Navigator.of(dialogCtx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(ok
                        ? (service.isCurrentRoomShared ? '已发布到共享房间列表' : '已从共享列表撤回')
                        : (service.lastError ?? '操作失败')),
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: const Text('复制邀请口令发给好友'),
              onPressed: () async {
                final text = await service.buildInviteShareText();
                if (text != null && text.isNotEmpty) {
                  await Clipboard.setData(ClipboardData(text: text));
                }
                if (!context.mounted) return;
                Navigator.of(dialogCtx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(text != null ? '已复制邀请文案与入房口令' : (service.lastError ?? '生成口令失败'))),
                );
              },
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogCtx).pop(), child: const Text('关闭')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final service = TogetherRoomService.instance;
    if (!service.isInRoom) return const SizedBox.shrink();
    final room = service.currentRoom!;
    final roleLabel = service.isHost
        ? '房主主控'
        : (service.followHost ? '成员跟播 · 仅房主可操控' : '已暂停跟随');
    final pillBg = widget.overDarkVideo
        ? Colors.black.withOpacity(0.56)
        : Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.92);
    final pillFg = widget.overDarkVideo
        ? Colors.white
        : Theme.of(context).colorScheme.onSurface;

    return Stack(
      children: [
        IgnorePointer(
          child: Padding(
            padding: const EdgeInsets.only(top: 52, left: 12, right: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(3, (laneIndex) {
                final laneItems = _activeFlights.where((f) => f.lane == laneIndex).toList();
                return SizedBox(
                  height: 28,
                  width: double.infinity,
                  child: Stack(
                    children: [
                      for (final flight in laneItems)
                        _DanmakuTrackBullet(
                          key: ValueKey('${flight.message.id}_${flight.createdAtMs}'),
                          message: flight.message,
                        ),
                    ],
                  ),
                );
              }),
            ),
          ),
        ),
        if (widget.showTopStatusPill)
          Positioned(
            top: widget.overDarkVideo ? 46 : 6,
            right: 12,
            child: SafeArea(
              bottom: false,
              child: Material(
                color: pillBg,
                borderRadius: BorderRadius.circular(999),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        room.roomType == TogetherRoomType.video ? Icons.live_tv_rounded : Icons.headphones_rounded,
                        size: 14,
                        color: service.isHost ? Colors.amberAccent : pillFg,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '${room.roomName} · ${room.memberCount > 0 ? room.memberCount : 1}/${room.maxMembers}人 · $roleLabel',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: pillFg),
                      ),
                      const SizedBox(width: 6),
                      if (service.isHost) ...[
                        InkWell(
                          onTap: () => service.syncActiveMediaToRoom(),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.amber.withOpacity(0.24),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text('推送房间', style: TextStyle(fontSize: 10.5, color: pillFg, fontWeight: FontWeight.w700)),
                          ),
                        ),
                        const SizedBox(width: 5),
                        InkWell(
                          key: const ValueKey('together_pill_invite_btn'),
                          onTap: () => _openInviteSheet(context),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.lightBlueAccent.withOpacity(0.22),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text('邀请', style: TextStyle(fontSize: 10.5, color: pillFg, fontWeight: FontWeight.w700)),
                          ),
                        ),
                      ] else ...[
                        InkWell(
                          onTap: () => service.setFollowHost(!service.followHost),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: pillFg.withOpacity(0.14),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(service.followHost ? '暂停跟播' : '恢复跟播',
                                style: TextStyle(fontSize: 10.5, color: pillFg, fontWeight: FontWeight.w600)),
                          ),
                        ),
                        const SizedBox(width: 5),
                        InkWell(
                          key: const ValueKey('together_pill_leave_btn'),
                          onTap: () => service.leaveRoom(),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.redAccent.withOpacity(0.24),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text('退出', style: TextStyle(fontSize: 10.5, color: pillFg, fontWeight: FontWeight.w600)),
                          ),
                        ),
                      ],
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: () => _openChatInput(context),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: pillFg.withOpacity(0.16),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text('发弹幕', style: TextStyle(fontSize: 10.5, color: pillFg, fontWeight: FontWeight.w600)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        TogetherLiveChatWindow(
          overDarkVideo: widget.overDarkVideo,
          controlsVisible: widget.controlsVisible,
          showGuestControlsInChat: !widget.showTopStatusPill,
          onOpenInvite: () => _openInviteSheet(context),
        ),
      ],
    );
  }
}

class _DanmakuTrackBullet extends StatelessWidget {
  final TogetherChatMessage message;

  const _DanmakuTrackBullet({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 1.0, end: -1.1),
      duration: const Duration(milliseconds: 5600),
      builder: (context, value, child) {
        return FractionalTranslation(
          translation: Offset(value, 0),
          child: child,
        );
      },
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: message.isOwner ? Colors.amber.withOpacity(0.28) : Colors.black.withOpacity(0.45),
            borderRadius: BorderRadius.circular(999),
            border: message.isOwner ? Border.all(color: Colors.amberAccent.withOpacity(0.75)) : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (message.isOwner) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color: Colors.amberAccent,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text('房主',
                      style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Colors.black)),
                ),
                const SizedBox(width: 4),
              ],
              Text(
                '${message.nickname}: ${message.content}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: message.isOwner ? FontWeight.w700 : FontWeight.w500,
                  color: message.isOwner ? Colors.amber.shade100 : Colors.white,
                  shadows: const [Shadow(color: Colors.black54, blurRadius: 3)],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
