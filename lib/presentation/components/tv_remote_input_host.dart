import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/device_profile.dart';
import '../../core/device/tv_remote_key_mapper.dart';
import 'tv_focus_navigation.dart';
import 'tv_focus_reveal.dart';

/// Shares TV input handling across TextField, TextFormField and modal routes.
class TvRemoteInputHost extends StatefulWidget {
  final Widget child;

  const TvRemoteInputHost({super.key, required this.child});

  static bool hasActiveIme(BuildContext context, TextEditingController controller) =>
      View.of(context).viewInsets.bottom > 0 ||
      (!controller.value.composing.isCollapsed && controller.value.composing.isValid);

  @override
  State<TvRemoteInputHost> createState() => _TvRemoteInputHostState();
}

class _TvRemoteInputHostState extends State<TvRemoteInputHost> with WidgetsBindingObserver {
  EditableTextState? _lastEditable;
  FocusNode? _dismissedInput;
  bool _restoreScheduled = false;
  bool _keyboardWasVisible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addEarlyKeyEventHandler(_handleKey);
    FocusManager.instance.addListener(_handleFocusChange);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_handleKey);
    FocusManager.instance.removeListener(_handleFocusChange);
    WidgetsBinding.instance.removeObserver(this);
    _lastEditable = null;
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    final editable = _focusedEditable();
    if (editable == null || !DeviceProfile.isTv(editable.context)) return;
    final visible = View.of(editable.context).viewInsets.bottom > 0;
    if (_keyboardWasVisible && !visible) _dismissedInput = editable.widget.focusNode;
    if (visible) _dismissedInput = null;
    _keyboardWasVisible = visible;
  }

  EditableTextState? _focusedEditable() {
    final editable = FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>();
    return editable?.context.findAncestorStateOfType<_TvRemoteInputHostState>() == this ? editable : null;
  }

  void _handleFocusChange() {
    final editable = _focusedEditable();
    if (editable != null) {
      if (_lastEditable != editable) {
        final arrivedByDpad =
            TvFocusReveal.takeDirectionalArrival(editable.widget.focusNode);
        _dismissedInput = arrivedByDpad ? editable.widget.focusNode : null;
        _keyboardWasVisible = View.of(editable.context).viewInsets.bottom > 0;
      }
      _lastEditable = editable;
      return;
    }
    final primary = FocusManager.instance.primaryFocus;
    if (primary != null && primary is! FocusScopeNode) {
      _lastEditable = null;
      _dismissedInput = null;
      _keyboardWasVisible = false;
      return;
    }
    if (_restoreScheduled || _lastEditable == null) return;
    _restoreScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _restoreScheduled = false;
      if (!mounted) return;
      final target = _lastEditable;
      final current = FocusManager.instance.primaryFocus;
      if (target == null || !target.mounted) {
        _lastEditable = null;
        return;
      }
      if (current != null && current is! FocusScopeNode) return;
      if (!DeviceProfile.isTv(target.context) || ModalRoute.of(target.context)?.isCurrent != true) return;
      final node = target.widget.focusNode;
      if (node.context == null ||
          !node.canRequestFocus ||
          target.widget.readOnly ||
          (current != null && current != node.enclosingScope)) return;
      node.requestFocus();
      // Recover a navigation target without reopening the just-dismissed IME.
      node.consumeKeyboardToken();
      _dismissedInput = node;
    });
  }

  bool get _isTvDevice =>
      DeviceProfile.overrideMode == FormFactorOverride.tv ||
      (DeviceProfile.overrideMode == FormFactorOverride.auto &&
          (DeviceProfile.nativeCapabilities?.isTvHardware ?? false));

  FocusScopeNode _deepestActiveScope(FocusNode? primary) {
    if (primary is FocusScopeNode) return primary;
    var scope = FocusManager.instance.rootScope;
    while (scope.focusedChild is FocusScopeNode) {
      scope = scope.focusedChild! as FocusScopeNode;
    }
    return scope;
  }

  KeyEventResult _handleKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final editable = _focusedEditable();
    if (editable == null) {
      if (_isTvDevice &&
          TvFocusReveal.direction(event.logicalKey) != null) {
        final primary = FocusManager.instance.primaryFocus;
        if (primary == null || primary is FocusScopeNode) {
          final first = TvDirectionalTraversalPolicy.findFirstFocusable(
            _deepestActiveScope(primary),
          );
          if (first != null) {
            TvFocusReveal.request(first);
            return KeyEventResult.handled;
          }
        }
      }
      return KeyEventResult.ignored;
    }
    if (!DeviceProfile.isTv(editable.context)) return KeyEventResult.ignored;
    final field = editable.widget;
    final key = event.logicalKey;
    final editing = TvRemoteInputHost.hasActiveIme(editable.context, field.controller);
    if (!field.readOnly && event is KeyRepeatEvent && TvRemoteKeyMapper.isInputActivationKey(key)) {
      return KeyEventResult.handled;
    }
    if (TvRemoteKeyMapper.isInputActivationKey(key) && !field.readOnly && !editing) {
      if (event is KeyDownEvent) {
        _dismissedInput = null;
        editable.requestKeyboard();
      }
      return KeyEventResult.handled;
    }
    if (TvRemoteKeyMapper.isBackKey(key) &&
        !field.readOnly &&
        (_dismissedInput != field.focusNode || editing || event is KeyRepeatEvent)) {
      _dismissedInput = field.focusNode;
      SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      return KeyEventResult.handled;
    }
    if (editing) return KeyEventResult.ignored;
    final direction = _navigationDirection(field, key);
    if (direction == null) return KeyEventResult.ignored;
    final node = field.focusNode;
    // Keep explicit field navigation (for example, input -> submit) ahead of
    // geometric fallback, which could otherwise land on an intervening clear button.
    final result = node.onKeyEvent?.call(node, event) ?? KeyEventResult.ignored;
    if (result != KeyEventResult.ignored) return result;
    return TvDirectionalTraversalPolicy.move(node, event);
  }

  TraversalDirection? _navigationDirection(EditableText field, LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.arrowUp) return TraversalDirection.up;
    if (key == LogicalKeyboardKey.arrowDown) return TraversalDirection.down;
    final value = field.controller.value;
    final selection = value.selection;
    if (value.text.isNotEmpty && (!selection.isValid || !selection.isCollapsed)) return null;
    if (key == LogicalKeyboardKey.arrowLeft && (value.text.isEmpty || selection.extentOffset == 0)) {
      return TraversalDirection.left;
    }
    if (key == LogicalKeyboardKey.arrowRight && (value.text.isEmpty || selection.extentOffset == value.text.length)) {
      return TraversalDirection.right;
    }
    return null;
  }

  KeyEventResult _handleFallbackDirectionKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (TvFocusReveal.direction(event.logicalKey) == null) return KeyEventResult.ignored;
    final primary = FocusManager.instance.primaryFocus;
    final ctx = primary?.context;
    if (!_isTvDevice && (ctx == null || !DeviceProfile.isTv(ctx))) return KeyEventResult.ignored;
    final editor = ctx?.findAncestorStateOfType<EditableTextState>();
    if (editor != null && TvRemoteInputHost.hasActiveIme(editor.context, editor.widget.controller)) {
      return KeyEventResult.ignored;
    }
    if (primary == null || primary is FocusScopeNode) {
      final first = TvDirectionalTraversalPolicy.findFirstFocusable(_deepestActiveScope(primary));
      if (first != null) {
        TvFocusReveal.request(first);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    return TvDirectionalTraversalPolicy.move(primary, event);
  }

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _handleFallbackDirectionKey,
        child: widget.child,
      );
}
