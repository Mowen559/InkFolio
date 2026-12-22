import 'package:flutter/material.dart';
import '../../../core/device/deep_breakpoints.dart';
import '../../../core/together/together_room_service.dart';

/// Video-room composer hosted by the player bottom controls so it stays above
/// the video overlay hit-test layer and can receive keyboard focus.
class TogetherLiveChatBottomComposer extends StatefulWidget {
  final double screenWidth;
  final bool isSmallScreen;
  final ValueChanged<bool>? onFocusChanged;

  const TogetherLiveChatBottomComposer(this.screenWidth, this.isSmallScreen,
      {super.key, this.onFocusChanged});

  @override
  State<TogetherLiveChatBottomComposer> createState() =>
      _TogetherLiveChatBottomComposerState();
}

class _TogetherLiveChatBottomComposerState
    extends State<TogetherLiveChatBottomComposer> {
  final TogetherRoomService _service = TogetherRoomService.instance;
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode(debugLabel: 'together-video-chat');
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onRoomChanged);
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _service.removeListener(_onRoomChanged);
    _focusNode.removeListener(_onFocusChanged);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onRoomChanged() {
    if (mounted) setState(() {});
  }

  void _onFocusChanged() {
    if (!mounted) return;
    setState(() {});
    widget.onFocusChanged?.call(_focusNode.hasFocus);
  }

  Future<void> _send(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || _sending || !_service.isInRoom) return;
    setState(() => _sending = true);
    try {
      final sent = await _service.sendChat(text);
      if (sent && mounted && raw == _controller.text) _controller.clear();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_service.isInRoom) return const SizedBox.shrink();
    final width = DeepBreakpoints.canSplitColumns(widget.screenWidth)
        ? 380.0
        : (widget.screenWidth - (widget.isSmallScreen ? 28 : 48))
            .clamp(150.0, 380.0)
            .toDouble();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: SizedBox(
          key: const ValueKey('together_video_chat_bottom_composer'),
          width: width,
          height: widget.isSmallScreen ? 34 : 38,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.48),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                  color: _focusNode.hasFocus
                      ? Colors.amberAccent.withOpacity(0.82)
                      : Colors.white.withOpacity(0.26)),
            ),
            child: Row(
              children: [
                const Padding(
                  padding: EdgeInsets.only(left: 11, right: 7),
                  child: Icon(Icons.chat_bubble_outline_rounded,
                      size: 15, color: Colors.white70),
                ),
                Expanded(
                  child: TextField(
                    key: const ValueKey('together_live_chat_input'),
                    controller: _controller,
                    focusNode: _focusNode,
                    enabled: !_sending,
                    maxLength: 80,
                    textInputAction: TextInputAction.send,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                    decoration: const InputDecoration(
                      counterText: '',
                      isDense: true,
                      border: InputBorder.none,
                      hintText: '说点什么...',
                      hintStyle: TextStyle(color: Colors.white70, fontSize: 12),
                      contentPadding: EdgeInsets.symmetric(vertical: 7),
                    ),
                    onTap: () {
                      FocusScope.of(context).requestFocus(_focusNode);
                      widget.onFocusChanged?.call(true);
                    },
                    onTapOutside: (_) => _focusNode.unfocus(),
                    onSubmitted: _send,
                  ),
                ),
                IconButton(
                  key: const ValueKey('together_live_chat_bottom_send_btn'),
                  onPressed: _sending ? null : () => _send(_controller.text),
                  padding: EdgeInsets.zero,
                  constraints: BoxConstraints.tightFor(
                    width: widget.isSmallScreen ? 34 : 38,
                    height: widget.isSmallScreen ? 32 : 36,
                  ),
                  icon: Icon(Icons.send_rounded,
                      size: 17,
                      color: _sending ? Colors.white38 : Colors.amberAccent),
                  tooltip: '发送消息',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
