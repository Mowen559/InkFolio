import 'package:flutter/material.dart';
import '../../../core/device/deep_breakpoints.dart';
import '../../../core/together/together_models.dart';
import '../../../core/together/together_room_service.dart';
import 'together_live_chat_input_bar.dart';

/// 音视频舞台全透明滚动房间消息流与轻量房间操作栏
class TogetherLiveChatWindow extends StatefulWidget {
  final bool overDarkVideo;
  final bool controlsVisible;
  final bool showGuestControlsInChat;
  final VoidCallback? onOpenInvite;

  const TogetherLiveChatWindow({
    super.key,
    this.overDarkVideo = true,
    this.controlsVisible = true,
    this.showGuestControlsInChat = false,
    this.onOpenInvite,
  });

  @override
  State<TogetherLiveChatWindow> createState() => _TogetherLiveChatWindowState();
}

class _TogetherLiveChatWindowState extends State<TogetherLiveChatWindow> {
  final ScrollController _scrollCtrl = ScrollController();
  final TextEditingController _inputCtrl = TextEditingController();
  bool _collapsed = false;
  bool _didInitPlacement = false;
  bool _sending = false;
  int _lastMsgCount = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didInitPlacement) {
      _didInitPlacement = true;
      // 仅超矮横屏音频窗默认收起；视频输入框独立放在播放器底栏。
      final size = MediaQuery.sizeOf(context);
      if (!widget.overDarkVideo &&
          DeepBreakpoints.isCompactWidth(size.width) &&
          size.height < 460) {
        _collapsed = true;
      }
    }
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _inputCtrl.dispose();
    super.dispose();
  }

  void _scheduleAutoScroll(int count) {
    if (count == _lastMsgCount) return;
    _lastMsgCount = count;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollCtrl.hasClients) return;
      _scrollCtrl.animateTo(
        _scrollCtrl.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _submitText(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final ok = await TogetherRoomService.instance.sendChat(text);
      if (ok && mounted && raw == _inputCtrl.text) {
        _inputCtrl.clear();
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = TogetherRoomService.instance;
    if (!service.isInRoom) return const SizedBox.shrink();
    final messages = service.chatMessages;
    _scheduleAutoScroll(messages.length);

    final size = MediaQuery.sizeOf(context);
    final screenW = size.width;
    final screenH = size.height;
    final isAudioWide = !widget.overDarkVideo && screenW >= 720;
    final isAudioPortrait = !widget.overDarkVideo && !isAudioWide;

    final bottomOffset = widget.overDarkVideo
        ? (widget.controlsVisible ? 148.0 : 16.0)
        : (isAudioWide ? 14.0 : (screenH * 0.31).clamp(184.0, 242.0));
    final dockRight = !widget.overDarkVideo;
    final rightOffset = isAudioWide ? 16.0 : (dockRight ? 12.0 : null);
    final leftOffset = dockRight ? null : 12.0;

    final theme = Theme.of(context);
    final isDarkAudio = theme.brightness == Brightness.dark;
    final fg =
        widget.overDarkVideo ? Colors.white : theme.colorScheme.onSurface;
    final muted = widget.overDarkVideo
        ? Colors.white70
        : theme.colorScheme.onSurface.withOpacity(0.58);
    final accent = widget.overDarkVideo
        ? Colors.amberAccent
        : (isDarkAudio ? Colors.amberAccent : const Color(0xFFB45309));
    final ownerBadgeBg = widget.overDarkVideo
        ? Colors.amberAccent
        : (isDarkAudio ? Colors.amberAccent : const Color(0xFFD97706));
    final ownerBadgeFg =
        widget.overDarkVideo || isDarkAudio ? Colors.black : Colors.white;
    final guestNickColor = widget.overDarkVideo
        ? const Color(0xFF7DD3FC)
        : (isDarkAudio ? const Color(0xFF7DD3FC) : const Color(0xFF0369A1));
    final pillFill = widget.overDarkVideo
        ? Colors.black.withOpacity(0.36)
        : theme.colorScheme.onSurface.withOpacity(isDarkAudio ? 0.14 : 0.07);
    final pillBorder = fg.withOpacity(widget.overDarkVideo ? 0.22 : 0.14);
    final textShadows = widget.overDarkVideo
        ? const [
            Shadow(color: Colors.black87, blurRadius: 4, offset: Offset(0, 1)),
            Shadow(color: Colors.black54, blurRadius: 8),
          ]
        : [
            Shadow(
              color: isDarkAudio ? Colors.black54 : Colors.white70,
              blurRadius: 3,
            ),
          ];

    if (_collapsed) {
      return Positioned(
        left: leftOffset,
        right: rightOffset,
        bottom: bottomOffset,
        child: SafeArea(
          top: false,
          child: InkWell(
            key: const ValueKey('together_live_chat_expand_pill'),
            onTap: () => setState(() => _collapsed = false),
            borderRadius: BorderRadius.circular(999),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: pillFill,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: pillBorder),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.forum_rounded, size: 13.5, color: accent),
                  const SizedBox(width: 5),
                  Text(
                    '互动 (${messages.length})',
                    style: TextStyle(
                        fontSize: 11, fontWeight: FontWeight.w600, color: fg),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final boxWidth = isAudioWide
        ? (screenW * 0.28).clamp(232.0, 288.0)
        : isAudioPortrait
            ? (screenW * 0.48).clamp(174.0, 224.0)
            : (screenW >= 720 ? 292.0 : (screenW * 0.66).clamp(218.0, 276.0));
    final chatHeight = isAudioPortrait
        ? (screenH - bottomOffset - 160).clamp(76.0, 148.0)
        : widget.overDarkVideo
            ? (screenH * 0.24).clamp(76.0, 128.0)
            : (screenH < 480 ? 78.0 : 126.0);

    return Positioned(
      left: leftOffset,
      right: rightOffset,
      bottom: bottomOffset,
      child: SafeArea(
        top: false,
        child: SizedBox(
          key: const ValueKey('together_live_chat_window'),
          width: boxWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 上部分：100% 全透明滚动消息流（无遮挡底框与边框）
              SizedBox(
                key: const ValueKey('together_live_chat_message_stream'),
                height: chatHeight,
                child: messages.isEmpty
                    ? Align(
                        alignment: Alignment.bottomLeft,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 2, vertical: 4),
                          child: Text(
                            widget.overDarkVideo
                                ? '透明互动消息流 · 发条弹幕或点 + 邀看'
                                : '透明互动消息 · 在下方输入即可开聊',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: muted,
                              height: 1.3,
                              shadows: textShadows,
                            ),
                          ),
                        ),
                      )
                    : ShaderMask(
                        shaderCallback: (rect) => const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            Colors.white,
                            Colors.white
                          ],
                          stops: [0.0, 0.20, 1.0],
                        ).createShader(rect),
                        blendMode: BlendMode.dstIn,
                        child: ListView.builder(
                          controller: _scrollCtrl,
                          padding: const EdgeInsets.only(top: 12, bottom: 2),
                          itemCount: messages.length,
                          itemBuilder: (_, idx) => _LiveChatRow(
                            message: messages[idx],
                            fgColor: fg,
                            mutedColor: muted,
                            ownerColor: accent,
                            ownerBadgeBg: ownerBadgeBg,
                            ownerBadgeFg: ownerBadgeFg,
                            guestColor: guestNickColor,
                            shadows: textShadows,
                          ),
                        ),
                      ),
              ),
              const SizedBox(height: 5),
              // 视频输入框放到底栏；消息流旁只保留房间操作，避免被底栏手势层盖住。
              TogetherLiveChatInputBar(
                service: service,
                controller: _inputCtrl,
                width: boxWidth,
                isSending: _sending,
                showGuestControls: widget.showGuestControlsInChat,
                showMessageComposer: !widget.overDarkVideo,
                onOpenInvite: widget.onOpenInvite,
                onSubmit: _submitText,
                onCollapse: () => setState(() => _collapsed = true),
                foregroundColor: fg,
                mutedColor: muted,
                accentColor: accent,
                pillFill: pillFill,
                pillBorder: pillBorder,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveChatRow extends StatelessWidget {
  final TogetherChatMessage message;
  final Color fgColor;
  final Color mutedColor;
  final Color ownerColor;
  final Color ownerBadgeBg;
  final Color ownerBadgeFg;
  final Color guestColor;
  final List<Shadow> shadows;

  const _LiveChatRow({
    required this.message,
    required this.fgColor,
    required this.mutedColor,
    required this.ownerColor,
    required this.ownerBadgeBg,
    required this.ownerBadgeFg,
    required this.guestColor,
    required this.shadows,
  });

  @override
  Widget build(BuildContext context) {
    final isSystem = message.type.toUpperCase() == 'SYSTEM';
    if (isSystem) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(
          '• ${message.content}',
          style: TextStyle(
              fontSize: 11, color: mutedColor, height: 1.25, shadows: shadows),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text.rich(
        TextSpan(
          children: [
            if (message.isOwner)
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Container(
                  margin: const EdgeInsets.only(right: 4),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color: ownerBadgeBg,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text('主播',
                      style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                          color: ownerBadgeFg)),
                ),
              ),
            TextSpan(
              text: '${message.nickname}：',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: message.isOwner ? ownerColor : guestColor,
                shadows: shadows,
              ),
            ),
            TextSpan(
              text: message.content,
              style: TextStyle(
                  fontSize: 11.5,
                  color: fgColor,
                  height: 1.25,
                  shadows: shadows),
            ),
          ],
        ),
      ),
    );
  }
}
