import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/browser/browser_dsl_store.dart';
import '../../../core/dsl/dsl_web_embed_controller.dart';
import '../../../core/kernel/contribution_models.dart';
import '../../../domain/dsl/deep_page_models.dart';
import '../../dsl/dsl_web_embed_bridge_wiring.dart';
import '../../dsl/dsl_web_embed_widget.dart';
import '../../dsl/dsl_web_media_launcher.dart';
import '../../kernel/browser_slot_hosts.dart';
import 'quark_browser_bars.dart';
import 'quark_browser_media_sheet.dart';
import 'quark_browser_models.dart';
import 'quark_browser_overlays.dart';
import 'quark_browser_start_page.dart';

/// 极简夸克风格浏览器壳（轻量化防闪退）：
/// - Windows 固定单活跃 WebView2 槽位（彻底规避多 HWND `CoreMessaging.dll` 并发销毁闪退）；
/// - 切回起始页只覆盖视图、不强拆底层 WebView2；
/// - 首次打开网页仅靠 `initialUrlRequest` 加载，绝不双发 `loadUrl` 触发初始化竞态；
/// - 启用 `lightweight: true`，跳过重型 X5 / CookieManager 注入，纯净稳定。
class QuarkBrowserShell extends StatefulWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final DslWebEmbedRegistry? registry;
  final DslWebEventEmitter onEmitEvent;

  const QuarkBrowserShell({
    super.key,
    required this.node,
    required this.props,
    required this.onEmitEvent,
    this.registry,
  });

  /// 自动识别并无损升级旧版缓存的 `browser-workbench*` JSON 为原生 `QuarkBrowserShell`
  ///（仅复用用户规则包自身的 `engines`/`bookmarks`，客户端零内置商业网址）。
  static Widget? tryBuildLegacyUpgrade({
    required DeepAppPackage pkg,
    required DeepNodeDefinition root,
    required Map<String, dynamic> state,
    Map<String, dynamic> route = const {},
    required DslWebEmbedRegistry? registry,
    required DslWebEventEmitter onEmitEvent,
  }) {
    final isLegacyTree = pkg.id.startsWith('browser-workbench') ||
        root.children.any((c) => c.id == 'bw_desktop_tab_row' || c.id == 'bw_btn_new_tab');
    if (!isLegacyTree) return null;
    if (root.children.any((c) =>
        c.type == 'WebEmbed' && '${c.props['chrome'] ?? ''}'.trim().toLowerCase() == 'quark')) {
      return null;
    }
    final routeUrl = '${route['initialUrl'] ?? route['url'] ?? ''}'.trim();
    final startUrl = routeUrl.isNotEmpty ? routeUrl : '${state['currentUrl'] ?? 'about:blank'}';
    final webNode = DeepNodeDefinition(
      id: 'mainBrowser',
      type: 'WebEmbed',
      props: {
        'chrome': 'quark',
        'url': startUrl,
        'ua': '${state['ua'] ?? ''}',
        if (state['engines'] is List) 'engines': state['engines'],
        if (state['bookmarks'] is List) 'bookmarks': state['bookmarks'],
      },
    );
    return QuarkBrowserShell(
      node: webNode,
      props: webNode.props,
      registry: registry,
      onEmitEvent: onEmitEvent,
    );
  }

  @override
  State<QuarkBrowserShell> createState() => _QuarkBrowserShellState();
}

class _QuarkBrowserShellState extends State<QuarkBrowserShell> {
  final TextEditingController _addrCtrl = TextEditingController();
  final FocusNode _addrFocus = FocusNode();
  final ValueNotifier<({bool loading, int progress})> _progressNotifier = ValueNotifier((loading: false, progress: 100));
  final List<QuarkTabEntry> _tabs = [];
  late final List<QuarkEngineOption> _engines;
  QuarkEngineOption? _activeEngine;
  List<BrowserBookmark> _savedBookmarks = const [];
  List<BrowserHistoryEntry> _history = const [];
  String _activeTabId = '';
  bool _showStart = true;
  String _mountedWebUrl = '';
  String _mountedWebUa = 'desktop';
  bool _hasMountedWeb = false;
  Timer? _historyDebounce;
  String _lastHistoryUrl = '';
  ContributedSlotDescriptor? _activeSlotPanel;
  int _seq = 1;

  QuarkTabEntry get _activeTab =>
      _tabs.firstWhere((t) => t.id == _activeTabId, orElse: () => _tabs.first);

  @override
  void initState() {
    super.initState();
    _engines = QuarkEngineOption.parseList(widget.props['engines']);
    _activeEngine = _engines.isNotEmpty ? _engines.first : null;
    final initialUrl = '${widget.props['url'] ?? ''}'.trim();
    final defaultUa = DslWebEmbedBridgeWiring.resolveInitialBrowserUa(
      propUa: widget.props['ua']?.toString(),
      uaExplicit: widget.props['uaExplicit'] == true,
    );
    final tab = QuarkTabEntry(
      id: 'qtab-${_seq++}',
      url: initialUrl.isEmpty ? 'about:blank' : initialUrl,
      ua: defaultUa,
    );
    _tabs.add(tab);
    _activeTabId = tab.id;
    _mountedWebUa = defaultUa;
    _showStart = tab.isStartPage;
    if (!tab.isStartPage) {
      _hasMountedWeb = true;
      _mountedWebUrl = tab.url;
    }
    _syncAddressBar();
    unawaited(_refreshStore());
  }

  @override
  void dispose() {
    _historyDebounce?.cancel();
    _progressNotifier.dispose();
    _addrFocus.dispose();
    _addrCtrl.dispose();
    super.dispose();
  }

  void _scheduleAppendHistory(String url, String title) {
    if (url.isEmpty || url == 'about:blank' || url == _lastHistoryUrl) return;
    _historyDebounce?.cancel();
    _historyDebounce = Timer(const Duration(milliseconds: 900), () {
      _lastHistoryUrl = url;
      unawaited(BrowserDslStore.instance.appendHistory(url: url, title: title));
    });
  }

  Future<void> _refreshStore() async {
    final bms = await BrowserDslStore.instance.getBookmarks();
    final hist = await BrowserDslStore.instance.getHistory();
    if (!mounted) return;
    setState(() {
      _savedBookmarks = bms;
      _history = hist;
    });
  }

  void _syncAddressBar() {
    _progressNotifier.value = (_showStart || _activeTab.isStartPage)
        ? (loading: false, progress: 100)
        : (loading: _activeTab.loading, progress: _activeTab.progress);
    if (_addrFocus.hasFocus) return;
    final u = (_showStart || _activeTab.isStartPage) ? '' : _activeTab.url;
    _addrCtrl.value = TextEditingValue(text: u, selection: TextSelection.collapsed(offset: u.length));
  }

  List<QuarkShortcutItem> _mergedShortcuts() => [
        ..._savedBookmarks.map(QuarkShortcutItem.fromBookmark),
        ...QuarkShortcutItem.parseExternal(widget.props['bookmarks']),
      ];

  void _submitInput(String raw) {
    final norm = normalizeDslWebUrl(raw, searchTemplate: _activeEngine?.urlTemplate);
    if (norm.blocked || (norm.url?.isEmpty ?? true)) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(norm.reason ?? '请输入有效网址或关键词')),
      );
      return;
    }
    _navigateActiveTab(norm.url!);
  }

  bool get _sniffEnabled => widget.props['enableSniffing'] != false;

  void _navigateActiveTab(String url, {String title = ''}) {
    final tab = _activeTab;
    setState(() {
      if (url != tab.url) tab.clearDetectedMedia();
      tab.url = url;
      if (title.isNotEmpty) tab.title = title;
      _showStart = false; _hasMountedWeb = true; _mountedWebUrl = url; _mountedWebUa = tab.ua;
      _syncAddressBar();
    });
    // 绝不在此处同时发 dispatchCommand('loadUrl')，避免与 initialUrlRequest 竞态双加载触发 WebView2 崩溃。
  }

  void _newTab() {
    final tab = QuarkTabEntry(id: 'qtab-${_seq++}', ua: _activeTab.ua);
    setState(() { _tabs.add(tab); _activeTabId = tab.id; _showStart = true; _syncAddressBar(); });
  }

  void _selectTab(String id) {
    if (!_tabs.any((t) => t.id == id)) return;
    setState(() {
      _activeTabId = id;
      final tab = _activeTab;
      _showStart = tab.isStartPage;
      if (!tab.isStartPage) { _hasMountedWeb = true; _mountedWebUrl = tab.url; _mountedWebUa = tab.ua; }
      _syncAddressBar();
    });
  }

  void _closeTab(String id) {
    setState(() {
      _tabs.removeWhere((t) => t.id == id);
      if (_tabs.isEmpty) {
        final fallback = QuarkTabEntry(id: 'qtab-${_seq++}', ua: _mountedWebUa);
        _tabs.add(fallback); _activeTabId = fallback.id; _showStart = true;
      } else if (_activeTabId == id) {
        _activeTabId = _tabs.last.id;
        final tab = _activeTab;
        _showStart = tab.isStartPage;
        if (!tab.isStartPage) { _mountedWebUrl = tab.url; _mountedWebUa = tab.ua; }
      }
      _syncAddressBar();
    });
  }

  void _closeAllTabs() {
    setState(() {
      final fallback = QuarkTabEntry(id: 'qtab-${_seq++}', ua: _mountedWebUa);
      _tabs..clear()..add(fallback);
      _activeTabId = fallback.id; _showStart = true; _syncAddressBar();
    });
  }

  void _goHome() => setState(() { _showStart = true; _syncAddressBar(); });

  Future<void> _toggleBookmarkCurrent() async {
    final tab = _activeTab;
    if (tab.isStartPage) return;
    final added = await BrowserDslStore.instance.toggleBookmark(
      BrowserBookmark(id: '', groupId: '收藏', title: tab.displayTitle, url: tab.url),
    );
    await _refreshStore();
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(added ? '已加入书签' : '已取消书签')),
    );
  }

  Future<void> _addShortcut() async {
    final created = await showQuarkAddShortcutDialog(context);
    if (created == null) return;
    final norm = normalizeDslWebUrl(created.url);
    if (norm.blocked || (norm.url?.isEmpty ?? true)) return;
    await BrowserDslStore.instance.upsertBookmark(
      BrowserBookmark(
        id: 'bm_${DateTime.now().millisecondsSinceEpoch}',
        groupId: '快捷方式',
        title: created.title,
        url: norm.url!,
      ),
    );
    await _refreshStore();
  }

  bool get _currentBookmarked =>
      !_showStart && !_activeTab.isStartPage && _savedBookmarks.any((b) => b.url == _activeTab.url);

  void _cmd(String command, [Map<String, dynamic> extra = const {}]) {
    unawaited(widget.registry?.dispatchCommand({
      'target': widget.node.id,
      'command': command,
      ...extra,
    }));
  }

  void _handleMenuAction(String v) {
    final tab = _activeTab;
    if (v == 'ua') {
      final next = tab.ua == 'desktop' ? 'mobile' : 'desktop';
      setState(() {
        tab.ua = next;
        _mountedWebUa = next;
      });
    } else if (v == 'clear') {
      if (_hasMountedWeb) _cmd('clearSiteData', {'url': tab.url});
    } else if (v == 'bookmarks') {
      unawaited(_openBookmarksSheet());
    } else if (v == 'history') {
      unawaited(_openHistorySheet());
    } else if (v == 'devtools') {
      _toggleFirstBrowserSlot();
    }
  }

  void _toggleFirstBrowserSlot() {
    final slots = resolveBrowserToolbarSlots();
    if (slots.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('暂未挂载浏览器扩展，可在「插槽管理 → 浏览器」导入或挂载')),
      );
      return;
    }
    _toggleBrowserSlot(slots.first);
  }

  void _openTabSwitcher() => unawaited(showQuarkTabSwitcherSheet(
        context,
        tabs: _tabs,
        activeTabId: _activeTabId,
        onSelectTab: _selectTab,
        onCloseTab: _closeTab,
        onNewTab: _newTab,
        onCloseAll: _closeAllTabs,
      ));

  void _toggleBrowserSlot(ContributedSlotDescriptor slot) {
    if (MediaQuery.sizeOf(context).width < 840) {
      unawaited(openBrowserSlotBottomSheet(context,
          descriptor: slot, currentUrl: _activeTab.url, currentTitle: _activeTab.displayTitle));
      return;
    }
    setState(() => _activeSlotPanel = _activeSlotPanel?.uniqueKey == slot.uniqueKey ? null : slot);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isMobile = width < 640;
    final tab = _activeTab;
    final showingStart = _showStart || tab.isStartPage;
    final slotButtons = BrowserToolbarSlotButtons(activeSlotKey: _activeSlotPanel?.uniqueKey, onTogglePanel: _toggleBrowserSlot);

    final mainStack = IndexedStack(
      index: showingStart ? 0 : 1,
      sizing: StackFit.expand,
      children: [
        QuarkBrowserStartPage(
          active: showingStart,
          engines: _engines,
          activeEngine: _activeEngine,
          shortcuts: _mergedShortcuts(),
          onSelectEngine: (e) => setState(() => _activeEngine = e),
          onSubmitSearch: _submitInput,
          onOpenShortcut: (s) => _navigateActiveTab(s.url, title: s.title),
          onAddShortcut: () => unawaited(_addShortcut()),
          onDeleteShortcut: (s) => unawaited(() async {
            await BrowserDslStore.instance.deleteBookmark(s.id);
            await _refreshStore();
          }()),
        ),
        if (_hasMountedWeb) _buildSingleStableWebView() else const SizedBox.shrink(),
      ],
    );

    return Column(
      children: [
        if (!isMobile)
          QuarkBrowserDesktopBar(
            tab: tab, addressController: _addrCtrl, addressFocus: _addrFocus, showStart: showingStart,
            isBookmarked: _currentBookmarked, tabCount: _tabs.length, trailingSlot: slotButtons,
            mediaCount: tab.detectedMediaList.length, onOpenMedia: () => unawaited(_openMediaSheet()),
            onBack: () => _cmd('goBack'), onForward: () => _cmd('goForward'), onReload: () => _cmd('reload'),
            onHome: _goHome, onSubmit: _submitInput, onToggleBookmark: () => unawaited(_toggleBookmarkCurrent()),
            onOpenTabSwitcher: _openTabSwitcher, onMenuAction: _handleMenuAction,
          ),
        if (!showingStart) DslWebEmbedBridgeWiring.buildInlineProgressBar(_progressNotifier),
        Expanded(
          child: BrowserResizableSlotLayout(
            browserBody: mainStack,
            activeSlot: _activeSlotPanel,
            currentUrl: tab.url,
            currentTitle: tab.displayTitle,
            onCloseSlot: () => setState(() => _activeSlotPanel = null),
            onShortcutToggle: _toggleFirstBrowserSlot,
            onToggleSpecificSlot: _toggleBrowserSlot,
          ),
        ),
        if (isMobile)
          QuarkBrowserMobileBar(
            tab: tab, showStart: showingStart, tabCount: _tabs.length, trailingSlot: slotButtons,
            mediaCount: tab.detectedMediaList.length, onOpenMedia: () => unawaited(_openMediaSheet()),
            onBack: () => _cmd('goBack'), onForward: () => _cmd('goForward'), onHome: _goHome,
            onOpenTabSwitcher: _openTabSwitcher, onMenuAction: _handleMenuAction,
          ),
      ],
    );
  }

  Widget _buildSingleStableWebView() {
    final eventNode = DeepNodeDefinition(
      id: widget.node.id, type: widget.node.type, props: widget.node.props,
      events: {
        'onUrlChange': const [{'type': '_u'}], 'onTitleChange': const [{'type': '_t'}],
        'onProgress': const [{'type': '_p'}], 'onNewTab': const [{'type': '_n'}],
        if (_sniffEnabled) 'onMediaDetected': const [{'type': '_m'}],
      },
    );
    return DslWebEmbedWidget(
      key: ValueKey('quark_single_web_${widget.node.id}'),
      node: eventNode, lightweight: true, enableMediaSniff: _sniffEnabled,
      showProgress: false, isTabActive: !_showStart && !_activeTab.isStartPage,
      registry: widget.registry,
      props: {'url': _mountedWebUrl, 'ua': _mountedWebUa, 'allowNewTabs': true},
      onEmitEvent: (acts, {event}) {
        if (!mounted || event == null) return;
        final kind = '${acts.firstOrNull?['type'] ?? ''}';
        if (kind == '_n') {
          final u = event['url']?.toString() ?? '';
          if (u.isNotEmpty) {
            final t = QuarkTabEntry(id: 'qtab-${_seq++}', url: u, ua: _mountedWebUa);
            setState(() { _tabs.add(t); _activeTabId = t.id; _showStart = false; _mountedWebUrl = u; _syncAddressBar(); });
          }
          return;
        }
        final tab = _activeTab;
        if (kind == '_m') {
          final rawHdr = event['headers'];
          final hdr = rawHdr is Map ? rawHdr.map((k, v) => MapEntry('$k', '$v')) : const <String, String>{};
          if (tab.addDetectedMedia(url: '${event['url'] ?? ''}', mediaType: '${event['mediaType'] ?? 'video'}', headers: hdr)) setState(() {});
          final outer = widget.node.events['onMediaDetected'];
          if (outer != null && outer.isNotEmpty) widget.onEmitEvent(outer, event: event);
        } else if (kind == '_u') {
          final u = event['url']?.toString() ?? '';
          if (u.isNotEmpty && u != tab.url && !tab.isStartPage) {
            if (u.split('#').first != tab.url.split('#').first) tab.clearDetectedMedia();
            setState(() { tab.url = u; _mountedWebUrl = u; _syncAddressBar(); });
            _scheduleAppendHistory(u, tab.displayTitle);
          }
        } else if (kind == '_t') {
          final title = event['title']?.toString() ?? '';
          if (title.isNotEmpty) setState(() => tab.title = title);
        } else if (kind == '_p') {
          final p = event['progress'];
          if (p is num) { tab.progress = p.toInt(); tab.loading = event['loading'] == true; _progressNotifier.value = (loading: tab.loading, progress: tab.progress); }
        }
      },
    );
  }

  Future<void> _openMediaSheet() => showQuarkDetectedMediaSheet(
        context,
        items: List<QuarkDetectedMedia>.unmodifiable(_activeTab.detectedMediaList),
        onPlay: (m) => unawaited(DslWebMediaLauncher.openDetectedMedia(context, url: m.url, headers: m.headers, title: _activeTab.displayTitle)),
        onClear: () => setState(() => _activeTab.clearDetectedMedia()),
      );

  Future<void> _openBookmarksSheet() async {
    await _refreshStore();
    if (!mounted) return;
    await showQuarkBookmarksSheet(
      context,
      bookmarks: _savedBookmarks,
      onOpenUrl: (u) => _navigateActiveTab(u),
      onDeleteBookmark: (id) => unawaited(BrowserDslStore.instance.deleteBookmark(id).then((_) => _refreshStore())),
      onAddBookmark: () => unawaited(_addShortcut()),
    );
  }

  Future<void> _openHistorySheet() async {
    await _refreshStore();
    if (!mounted) return;
    await showQuarkHistorySheet(
      context,
      history: _history,
      onOpenUrl: (u) => _navigateActiveTab(u),
      onDeleteItem: (id) => unawaited(BrowserDslStore.instance.deleteHistoryItem(id).then((_) => _refreshStore())),
      onClearAll: () => unawaited(BrowserDslStore.instance.clearHistory().then((_) => _refreshStore())),
    );
  }
}
