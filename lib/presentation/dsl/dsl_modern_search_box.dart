import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/device_profile.dart';
import '../../core/dsl/dsl_search_history_store.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_search_popover_panel.dart';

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
  final FocusNode _submitFocus = FocusNode();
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
    _submitFocus.dispose();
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
        _hotItems = _normalizeItems(raw, defaultBadge: '热搜').take(12).toList();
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
      final remoteHits = _normalizeItems(raw);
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

  List<Map<String, String>> _normalizeItems(dynamic raw, {String defaultBadge = ''}) {
    if (raw is! List) return const [];
    final out = <Map<String, String>>[];
    for (final e in raw) {
      if (e is String && e.trim().isNotEmpty) {
        out.add({'title': e.trim(), 'subtitle': '', 'badge': defaultBadge});
      } else if (e is Map) {
        final title = '${e['keyword'] ?? e['title'] ?? e['name'] ?? ''}'.trim();
        if (title.isEmpty) continue;
        final subtitle = '${e['subtitle'] ?? e['artist'] ?? ''}'.trim();
        final badge = '${e['badge'] ?? e['type'] ?? e['category'] ?? defaultBadge}'.trim();
        out.add({'title': title, 'subtitle': subtitle, 'badge': badge});
      }
    }
    return out;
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

  void _enterEditMode() {
    setState(() => _editing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _inputFocus.requestFocus();
        _openPopover();
      }
    });
  }

  void _exitEditModeToOuter() {
    if (_overlayCtrl.isShowing) _overlayCtrl.hide();
    _inputFocus.unfocus();
    setState(() => _editing = false);
    _outerFocus.requestFocus();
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
                  scaleMultiplier: 1.02,
                  borderRadius: BorderRadius.circular(20),
                  onTap: _enterEditMode,
                  onCustomKeyEvent: (node, event) {
                    if (event is! KeyDownEvent || !node.hasPrimaryFocus) return KeyEventResult.ignored;
                    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                      _submitFocus.requestFocus();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  builder: (_, isOuterFocused) {
                    return Focus(
                      onKeyEvent: (_, event) {
                        if (!_editing || event is! KeyDownEvent) return KeyEventResult.ignored;
                        if (event.logicalKey == LogicalKeyboardKey.escape ||
                            event.logicalKey == LogicalKeyboardKey.goBack ||
                            event.logicalKey == LogicalKeyboardKey.arrowDown ||
                            event.logicalKey == LogicalKeyboardKey.arrowUp) {
                          final dir = event.logicalKey == LogicalKeyboardKey.arrowUp
                              ? TraversalDirection.up
                              : TraversalDirection.down;
                          _exitEditModeToOuter();
                          if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
                              event.logicalKey == LogicalKeyboardKey.arrowUp) {
                            _outerFocus.focusInDirection(dir);
                          }
                          return KeyEventResult.handled;
                        }
                        if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                          final sel = _ctrl.selection;
                          if (_ctrl.text.isEmpty || (sel.isValid && sel.baseOffset >= _ctrl.text.length)) {
                            _inputFocus.unfocus();
                            if (_overlayCtrl.isShowing) _overlayCtrl.hide();
                            setState(() => _editing = false);
                            _submitFocus.requestFocus();
                            return KeyEventResult.handled;
                          }
                        }
                        return KeyEventResult.ignored;
                      },
                      child: Container(
                        height: 36,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: (_editing || isOuterFocused)
                                ? theme.colorScheme.primary
                                : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                            width: (_editing || isOuterFocused) ? 1.5 : 0.8,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.search_rounded, size: 16, color: theme.hintColor),
                            const SizedBox(width: 6),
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
                                    style: const TextStyle(fontSize: 12.5),
                                    decoration: InputDecoration(
                                      hintText: widget.placeholder.isNotEmpty ? widget.placeholder : '搜索影片、剧集、演员...',
                                      hintStyle: TextStyle(fontSize: 12, color: theme.hintColor),
                                      border: InputBorder.none,
                                      isDense: true,
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                    onChanged: (val) {
                                      setState(() {});
                                      _scheduleSuggest(val);
                                    },
                                    onTap: () {
                                      if (!_editing) setState(() => _editing = true);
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
                            if (_ctrl.text.isNotEmpty)
                              GestureDetector(
                                onTap: () {
                                  _ctrl.clear();
                                  setState(() => _suggestItems = const []);
                                  _openPopover();
                                },
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 4),
                                  child: Icon(Icons.close_rounded, size: 14, color: theme.hintColor),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(width: 6),
              TvFocusable(
                focusNode: _submitFocus,
                scaleMultiplier: 1.06,
                borderRadius: BorderRadius.circular(20),
                onTap: () => _submitKeyword(_ctrl.text),
                onCustomKeyEvent: (node, event) {
                  if (event is! KeyDownEvent || !node.hasPrimaryFocus) return KeyEventResult.ignored;
                  if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                    _outerFocus.requestFocus();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Text('搜索', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOverlayPopover(BuildContext context) {
    final query = _ctrl.text.trim();
    final hasEmptyContent = _history.isNotEmpty || _hotItems.isNotEmpty || _loadingHot;
    if (query.isEmpty && !hasEmptyContent) return const SizedBox.shrink();
    if (query.isNotEmpty && _suggestItems.isEmpty && !_loadingSuggest) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final screenW = MediaQuery.sizeOf(context).width;
    final cardW = math.min(_overlayWidth, screenW - 24);

    return Positioned(
      left: 0,
      top: 0,
      child: CompositedTransformFollower(
        link: _layerLink,
        showWhenUnlinked: false,
        offset: const Offset(0, 42),
        child: TextFieldTapRegion(
          child: TapRegion(
            groupId: _tapGroupId,
            child: Material(
              elevation: 8,
              color: isDark ? const Color(0xFF1E293B) : Colors.white,
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: Container(
                width: cardW,
                constraints: const BoxConstraints(maxHeight: 360),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                    width: 0.9,
                  ),
                ),
                child: DslSearchPopoverPanel(
                  query: query,
                  showHistory: widget.showHistory,
                  loadingHot: _loadingHot,
                  loadingSuggest: _loadingSuggest,
                  history: _history,
                  hotItems: _hotItems,
                  suggestItems: _suggestItems,
                  onSelectKeyword: _submitKeyword,
                  onClearHistory: _clearHistory,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
