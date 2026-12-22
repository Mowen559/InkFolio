import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/device_profile.dart';
import '../../core/dsl/dsl_search_history_store.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_modern_search_bar_controls.dart';

typedef DslPipelineQueryCallback = Future<dynamic> Function(
  String pipeline, {
  Map<String, dynamic>? extraState,
});

/// 极简高定胶囊快搜框：支持本应用搜索历史、热搜推荐、输入实时联想防抖气泡及 TV 方向键防死锁
class DslModernSearchBox extends StatefulWidget {
  final String initialText;
  final String placeholder;
  final ValueChanged<String> onSubmit;
  final String appId;
  final bool showHistory;
  final String suggestPipeline;
  final String hotSearchPipeline;
  final DslPipelineQueryCallback? onQueryPipeline;

  const DslModernSearchBox({
    super.key,
    required this.initialText,
    required this.placeholder,
    required this.onSubmit,
    this.appId = '',
    this.showHistory = true,
    this.suggestPipeline = '',
    this.hotSearchPipeline = '',
    this.onQueryPipeline,
  });

  @override
  State<DslModernSearchBox> createState() => _DslModernSearchBoxState();
}

class _DslModernSearchBoxState extends State<DslModernSearchBox> {
  late final TextEditingController _ctrl = TextEditingController(text: widget.initialText);
  final FocusNode _outerFocus = FocusNode();
  final FocusNode _inputFocus = FocusNode();
  final FocusNode _clearFocus = FocusNode();
  final FocusNode _submitFocus = FocusNode();
  final FocusNode _firstPopoverFocus = FocusNode();
  final FocusScopeNode _popoverFocusScope = FocusScopeNode();
  final OverlayPortalController _overlayCtrl = OverlayPortalController();
  final LayerLink _layerLink = LayerLink();
  final GlobalKey _barKey = GlobalKey();
  late final Object _tapGroupId = Object();

  bool _editing = false;
  bool _loadingHot = false;
  bool _loadingSuggest = false;
  bool _hotLoaded = false;
  double _overlayWidth = 360;
  int _suggestEpoch = 0;
  Timer? _debounce;

  List<String> _history = const [];
  List<Map<String, String>> _hotItems = const [];
  List<Map<String, String>> _suggestItems = const [];

  @override
  void initState() {
    super.initState();
    _inputFocus.addListener(_onInputFocusChanged);
    _loadHistory();
  }

  @override
  void didUpdateWidget(covariant DslModernSearchBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.appId != widget.appId) {
      _hotLoaded = false;
      _hotItems = const [];
      _loadHistory();
    }
    if (!_inputFocus.hasFocus &&
        oldWidget.initialText != widget.initialText &&
        widget.initialText != _ctrl.text) {
      _ctrl.text = widget.initialText;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _inputFocus.removeListener(_onInputFocusChanged);
    _ctrl.dispose();
    _outerFocus.dispose();
    _inputFocus.dispose();
    _clearFocus.dispose();
    _submitFocus.dispose();
    _firstPopoverFocus.dispose();
    _popoverFocusScope.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    if (!widget.showHistory || widget.appId.isEmpty) return;
    final items = await DslSearchHistoryStore.load(widget.appId);
    if (mounted) setState(() => _history = items);
  }

  void _onInputFocusChanged() {
    if (_inputFocus.hasFocus) {
      _openPopover();
    } else if (mounted && _editing) {
      setState(() => _editing = false);
    }
  }

  void _openPopover() {
    final box = _barKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      _overlayWidth = math.max(box.size.width, 340);
    }
    final canShowAny = widget.showHistory ||
        widget.hotSearchPipeline.isNotEmpty ||
        widget.suggestPipeline.isNotEmpty;
    if (!canShowAny) return;
    if (!_overlayCtrl.isShowing) _overlayCtrl.show();
    if (_ctrl.text.trim().isEmpty) {
      _loadHistory();
      _ensureHotLoaded();
    } else {
      _scheduleSuggest(_ctrl.text);
    }
  }

  void _closeOverlay() {
    if (_overlayCtrl.isShowing) _overlayCtrl.hide();
    if (_inputFocus.hasFocus) _inputFocus.unfocus();
    if (mounted && _editing) setState(() => _editing = false);
  }

  Future<void> _ensureHotLoaded() async {
    if (_hotLoaded || _loadingHot || widget.hotSearchPipeline.isEmpty || widget.onQueryPipeline == null) return;
    setState(() => _loadingHot = true);
    try {
      final raw = await widget.onQueryPipeline!(widget.hotSearchPipeline);
      if (!mounted) return;
      setState(() {
        _hotItems = normalizeDslSearchItems(raw, defaultBadge: '热搜').take(12).toList();
        _hotLoaded = true;
      });
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loadingHot = false);
    }
  }

  void _scheduleSuggest(String rawText) {
    _debounce?.cancel();
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _suggestItems = const [];
        _loadingSuggest = false;
      });
      _ensureHotLoaded();
      return;
    }
    if (widget.suggestPipeline.isEmpty || widget.onQueryPipeline == null) {
      setState(() {
        _suggestItems = _matchHistorySuggestions(trimmed);
        _loadingSuggest = false;
      });
      return;
    }
    setState(() => _loadingSuggest = true);
    _debounce = Timer(const Duration(milliseconds: 220), () => _fetchSuggestions(trimmed));
  }

  Future<void> _fetchSuggestions(String trimmed) async {
    final myEpoch = ++_suggestEpoch;
    try {
      final raw = await widget.onQueryPipeline!(
        widget.suggestPipeline,
        extraState: {'suggestKeyword': trimmed, 'keyword': trimmed},
      );
      if (!mounted || myEpoch != _suggestEpoch) return;
      final localHits = _matchHistorySuggestions(trimmed);
      final remoteHits = normalizeDslSearchItems(raw);
      final seen = <String>{};
      final merged = <Map<String, String>>[];
      for (final item in [...localHits, ...remoteHits]) {
        final key = '${item['title']}|${item['subtitle']}';
        if (seen.add(key)) merged.add(item);
      }
      setState(() {
        _suggestItems = merged.take(10).toList();
        _loadingSuggest = false;
      });
    } catch (_) {
      if (mounted && myEpoch == _suggestEpoch) {
        setState(() {
          _suggestItems = _matchHistorySuggestions(trimmed);
          _loadingSuggest = false;
        });
      }
    }
  }

  List<Map<String, String>> _matchHistorySuggestions(String query) {
    final lower = query.toLowerCase();
    return _history
        .where((h) => h.toLowerCase().contains(lower))
        .take(3)
        .map((h) => {'title': h, 'subtitle': '', 'badge': '历史'})
        .toList();
  }

  Future<void> _submitKeyword(String raw) async {
    final kw = raw.trim();
    if (_overlayCtrl.isShowing) _overlayCtrl.hide();
    if (kw.isNotEmpty && widget.showHistory && widget.appId.isNotEmpty) {
      final updated = await DslSearchHistoryStore.record(widget.appId, kw);
      if (mounted) setState(() => _history = updated);
    }
    if (_ctrl.text != kw) {
      _ctrl.value = TextEditingValue(text: kw, selection: TextSelection.collapsed(offset: kw.length));
    }
    if (_inputFocus.hasFocus) _inputFocus.unfocus();
    widget.onSubmit(kw);
  }

  Future<void> _clearHistory() async {
    if (widget.appId.isEmpty) return;
    await DslSearchHistoryStore.clear(widget.appId);
    if (mounted) setState(() => _history = const []);
  }

  bool get _hasPopoverContent {
    final q = _ctrl.text.trim();
    return q.isEmpty
        ? ((widget.showHistory && _history.isNotEmpty) || _hotItems.isNotEmpty)
        : _suggestItems.isNotEmpty;
  }

  bool _focusPopoverFirst() {
    if (!_hasPopoverContent) return false;
    if (!_overlayCtrl.isShowing) _openPopover();
    _inputFocus.unfocus();
    if (mounted && _editing) setState(() => _editing = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_firstPopoverFocus.canRequestFocus) {
        _firstPopoverFocus.requestFocus();
      } else {
        _popoverFocusScope.descendants
            .where((d) => d != _popoverFocusScope && d.canRequestFocus && !d.skipTraversal)
            .firstOrNull
            ?.requestFocus();
      }
    });
    return true;
  }

  void _enterEditMode() {
    setState(() => _editing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _inputFocus.requestFocus();
        _openPopover();
      }
    });
  }

  void _exitEditModeToFocus(FocusNode target, {bool hideOverlay = true}) {
    if (hideOverlay && _overlayCtrl.isShowing) _overlayCtrl.hide();
    _inputFocus.unfocus();
    if (mounted) setState(() => _editing = false);
    target.requestFocus();
  }

  void _exitEditModeToOuter() => _exitEditModeToFocus(_outerFocus);

  KeyEventResult _handleInputKey(FocusNode node, KeyEvent event) {
    if (!_editing || event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
      _exitEditModeToOuter();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (_focusPopoverFirst()) return KeyEventResult.handled;
      _exitEditModeToOuter();
      _outerFocus.focusInDirection(TraversalDirection.down);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _exitEditModeToOuter();
      _outerFocus.focusInDirection(TraversalDirection.up);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      final sel = _ctrl.selection;
      if (_ctrl.text.isEmpty || (sel.isValid && sel.baseOffset >= _ctrl.text.length)) {
        _exitEditModeToFocus(_ctrl.text.isNotEmpty ? _clearFocus : _submitFocus);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    return OverlayPortal(
      controller: _overlayCtrl,
      overlayChildBuilder: (_) => _buildOverlayPopover(context),
      child: TapRegion(
        groupId: _tapGroupId,
        onTapOutside: (_) => _closeOverlay(),
        child: CompositedTransformTarget(
          link: _layerLink,
          child: Row(
            key: _barKey,
            children: [
              Expanded(
                child: TvFocusable(
                  focusNode: _outerFocus,
                  scaleMultiplier: isTv ? 1.02 : 1.0,
                  borderRadius: BorderRadius.circular(20),
                  showFocusBorder: false,
                  showFocusShadow: false,
                  onTap: _enterEditMode,
                  onCustomKeyEvent: (node, event) {
                    if (event is! KeyDownEvent || !node.hasPrimaryFocus) return KeyEventResult.ignored;
                    final key = event.logicalKey;
                    if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
                      if (_overlayCtrl.isShowing) {
                        _closeOverlay();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    }
                    if (key == LogicalKeyboardKey.arrowRight) {
                      (_ctrl.text.isNotEmpty ? _clearFocus : _submitFocus).requestFocus();
                      return KeyEventResult.handled;
                    }
                    if (key == LogicalKeyboardKey.arrowDown && _focusPopoverFirst()) {
                      return KeyEventResult.handled;
                    }
                    if (key == LogicalKeyboardKey.arrowUp && _overlayCtrl.isShowing) {
                      _closeOverlay();
                    }
                    return KeyEventResult.ignored;
                  },
                  builder: (_, isOuterFocused) {
                    final activeRing = _editing || isOuterFocused;
                    return Focus(
                      onKeyEvent: _handleInputKey,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        height: 40,
                        padding: const EdgeInsets.only(left: 14, right: 6),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: activeRing
                                ? theme.colorScheme.primary
                                : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                            width: activeRing ? (isTv ? 2.0 : 1.5) : 0.9,
                          ),
                          boxShadow: activeRing
                              ? [
                                  BoxShadow(
                                    color: theme.colorScheme.primary.withOpacity(isDark ? 0.22 : 0.14),
                                    blurRadius: isTv ? 12 : 8,
                                  ),
                                ]
                              : null,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.search_rounded,
                              size: 16,
                              color: activeRing ? theme.colorScheme.primary : theme.hintColor,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _enterEditMode,
                                child: AbsorbPointer(
                                  absorbing: isTv && !_editing,
                                  child: TextField(
                                    controller: _ctrl,
                                    focusNode: _inputFocus,
                                    canRequestFocus: !isTv || _editing,
                                    textAlignVertical: TextAlignVertical.center,
                                    style: const TextStyle(fontSize: 13, height: 1.25),
                                    decoration: InputDecoration(
                                      isCollapsed: true,
                                      filled: false,
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      disabledBorder: InputBorder.none,
                                      errorBorder: InputBorder.none,
                                      focusedErrorBorder: InputBorder.none,
                                      hintText: widget.placeholder.isNotEmpty ? widget.placeholder : '搜索影片、剧集、演员...',
                                      hintStyle: TextStyle(fontSize: 12.5, color: theme.hintColor),
                                    ),
                                    onChanged: (val) {
                                      setState(() {});
                                      _scheduleSuggest(val);
                                    },
                                    onTap: () {
                                      if (!_editing) setState(() => _editing = true);
                                      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
                                      _openPopover();
                                    },
                                    onSubmitted: (kw) {
                                      _submitKeyword(kw);
                                      if (isTv) _exitEditModeToOuter();
                                    },
                                  ),
                                ),
                              ),
                            ),
                            ValueListenableBuilder<TextEditingValue>(
                              valueListenable: _ctrl,
                              builder: (_, val, __) => val.text.isEmpty
                                  ? const SizedBox.shrink()
                                  : DslSearchClearButton(
                                      focusNode: _clearFocus,
                                      onTap: () {
                                        _ctrl.clear();
                                        setState(() => _suggestItems = const []);
                                        if (isTv) {
                                          _outerFocus.requestFocus();
                                          _openPopover();
                                        } else {
                                          _enterEditMode();
                                        }
                                      },
                                      onLeft: () => _outerFocus.requestFocus(),
                                      onRight: () => _submitFocus.requestFocus(),
                                      onDown: _focusPopoverFirst,
                                    ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(width: 8),
              DslSearchSubmitButton(
                focusNode: _submitFocus,
                onTap: () => _submitKeyword(_ctrl.text),
                onLeft: () => (_ctrl.text.isNotEmpty ? _clearFocus : _outerFocus).requestFocus(),
                onDown: _focusPopoverFirst,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOverlayPopover(BuildContext context) {
    return DslSearchPopoverOverlay(
      layerLink: _layerLink,
      tapGroupId: _tapGroupId,
      overlayWidth: _overlayWidth,
      query: _ctrl.text.trim(),
      showHistory: widget.showHistory,
      loadingHot: _loadingHot,
      loadingSuggest: _loadingSuggest,
      history: _history,
      hotItems: _hotItems,
      suggestItems: _suggestItems,
      onSelectKeyword: _submitKeyword,
      onClearHistory: _clearHistory,
      popoverFocusScope: _popoverFocusScope,
      firstKeywordFocus: _firstPopoverFocus,
      onExitUp: () => _outerFocus.requestFocus(),
      onDismiss: () {
        _closeOverlay();
        _outerFocus.requestFocus();
      },
    );
  }
}
