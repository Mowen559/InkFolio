import 'contribution_models.dart';

/// 命名插槽、两层样式主题与 MCP 动态工具注册表
class SlotAndExtensionRegistry {
  static const int maxSlotDepth = 2;
  static final RegExp _appScopedSlotRegex =
      RegExp(r'^app:[a-zA-Z0-9._-]+\.[a-zA-Z0-9._-]+$');
  static final RegExp _customSlotRegex =
      RegExp(r'^custom\.[a-zA-Z0-9][a-zA-Z0-9._-]{1,47}$');

  static const Set<String> allowedSlots = {
    'home.surface',
    'home.widgets',
    'home.quickActions',
    'sidebar.nav',
    'sidebar.panel',
    'toolbar.global',
    'player.controlBar',
    'player.moreMenu',
    'player.sidePanel',
    'player.overlay',
    'player.bottomBar.slot1',
    'player.bottomBar.slot2',
    'player.bottomBar.slot3',
    'player.bottomBar.slot4',
    'reader.toolbar',
    'file.contextMenu',
    'detail.actions',
    'browser.newTab',
    'browser.toolbar',
  };

  final Set<String> _customSlotNames = {};

  Set<String> get customSlotNames => Set.unmodifiable(_customSlotNames);

  void setCustomSlotNames(Iterable<String> names) {
    _customSlotNames
      ..clear()
      ..addAll(names.map((e) => e.trim()).where(_customSlotRegex.hasMatch));
  }

  static bool isValidSlotName(String raw) {
    final clean = raw.trim();
    return allowedSlots.contains(clean) || _appScopedSlotRegex.hasMatch(clean);
  }

  /// 实例级插槽名校验：同时认可内置宿主槽位、`app:<appId>.<slot>` 以及已注册自定义插槽 `custom.*`
  bool acceptsSlotName(String raw) {
    final clean = raw.trim();
    return isValidSlotName(clean) || _customSlotNames.contains(clean);
  }

  static String scopedSlotName(String appId, String slotName) =>
      'app:${appId.trim()}.${slotName.trim()}';

  final List<ContributedSlotDescriptor> _slots = [];
  final List<ContributedSlotDescriptor> _userMounts = [];
  final List<ContributedThemeDescriptor> _themes = [];
  final List<ContributedMcpToolDescriptor> _mcpTools = [];
  final Set<String> _disabledSlotKeys = {};
  final Map<String, int> _slotOrder = {};
  final Set<String> _enabledVariantKeys = {};
  final Set<String> _disabledMcpKeys = {};
  String? _activeHomeSurfaceKey;

  String? get activeHomeSurfaceKey => _activeHomeSurfaceKey;

  void setActiveHomeSurface(String? uniqueKey) {
    final clean = uniqueKey?.trim();
    if (clean == null || clean.isEmpty) {
      _activeHomeSurfaceKey = null;
      return;
    }
    _activeHomeSurfaceKey = clean;
    _disabledSlotKeys.remove(clean);
  }

  /// 返回当前唯一激活的 `home.surface` 插槽（单选互斥，未设置时返回 `null`）
  ContributedSlotDescriptor? resolveActiveHomeSurface() {
    final key = _activeHomeSurfaceKey;
    if (key == null || key.isEmpty) return null;
    for (final s in resolveSlot('home.surface', evalContext: const {'surface': 'home'})) {
      if (s.uniqueKey == key) return s;
    }
    return null;
  }

  void registerBundle(ContributionBundle bundle) {
    unregisterByProvider(bundle.providerId);
    for (final s in bundle.slots) {
      if (acceptsSlotName(s.slot)) _slots.add(s);
    }
    _themes.addAll(bundle.themes);
    _mcpTools.addAll(bundle.mcpTools);
  }

  void setUserMounts(List<ContributedSlotDescriptor> mounts) {
    _userMounts
      ..clear()
      ..addAll(mounts.where((m) => acceptsSlotName(m.slot)));
  }

  List<ContributedSlotDescriptor> get allRegisteredSlots =>
      List.unmodifiable([..._slots, ..._userMounts]);

  void unregisterByProvider(String providerId) {
    _slots.removeWhere((s) => s.providerId == providerId);
    _themes.removeWhere((t) => t.providerId == providerId);
    _mcpTools.removeWhere((m) => m.providerId == providerId);
  }

  bool isSlotEnabled(String uniqueKey) => !_disabledSlotKeys.contains(uniqueKey);

  void setSlotEnabled(String uniqueKey, bool enabled) {
    if (enabled) {
      _disabledSlotKeys.remove(uniqueKey);
    } else {
      _disabledSlotKeys.add(uniqueKey);
      if (_activeHomeSurfaceKey == uniqueKey) _activeHomeSurfaceKey = null;
    }
  }

  void setSlotOrder(List<String> orderedKeys) {
    _slotOrder.clear();
    for (var i = 0; i < orderedKeys.length; i++) {
      _slotOrder[orderedKeys[i]] = i;
    }
  }

  List<ContributedSlotDescriptor> resolveSlot(
    String slotName, {
    Map<String, dynamic> evalContext = const {},
    bool onlyEnabled = true,
  }) {
    final all = [..._slots, ..._userMounts];
    final items = all.where((s) {
      if (s.slot != slotName) return false;
      if (onlyEnabled && _disabledSlotKeys.contains(s.uniqueKey)) return false;
      return matchesWhen(s.when, evalContext);
    }).toList();

    items.sort((a, b) {
      final oa = _slotOrder[a.uniqueKey] ?? a.order;
      final ob = _slotOrder[b.uniqueKey] ?? b.order;
      return oa.compareTo(ob);
    });
    return items;
  }

  static bool matchesWhen(String? expr, Map<String, dynamic> ctx) {
    if (expr == null || expr.trim().isEmpty) return true;
    var clean = expr.trim();
    if (clean.startsWith(r'${') && clean.endsWith('}') && clean.length >= 4) {
      clean = clean.substring(2, clean.length - 1).trim();
    }
    if (clean.isEmpty) return true;
    for (final orBranch in clean.split('||')) {
      final parts = orBranch.split('&&');
      if (parts.every((part) => _evalWhenAtom(part.trim(), ctx))) return true;
    }
    return false;
  }

  static bool _evalWhenAtom(String atom, Map<String, dynamic> ctx) {
    if (atom.isEmpty) return true;
    if (atom.startsWith('!')) return !_evalWhenAtom(atom.substring(1).trim(), ctx);
    String unquote(String raw) {
      final t = raw.trim();
      if ((t.startsWith("'") && t.endsWith("'")) || (t.startsWith('"') && t.endsWith('"'))) {
        return t.substring(1, t.length - 1);
      }
      return t;
    }
    final eqMatch = RegExp(r'^([a-zA-Z0-9_.]+)\s*==\s*(.+)$').firstMatch(atom);
    if (eqMatch != null) {
      return '${_readCtx(ctx, eqMatch.group(1)!)}' == unquote(eqMatch.group(2)!);
    }
    final neqMatch = RegExp(r'^([a-zA-Z0-9_.]+)\s*!=\s*(.+)$').firstMatch(atom);
    if (neqMatch != null) {
      return '${_readCtx(ctx, neqMatch.group(1)!)}' != unquote(neqMatch.group(2)!);
    }
    if (atom == 'true') return true;
    if (atom == 'false') return false;
    return _readCtx(ctx, atom) == true;
  }

  static dynamic _readCtx(Map<String, dynamic> ctx, String key) {
    dynamic cur = ctx;
    for (final seg in key.split('.')) {
      if (cur is Map) {
        cur = cur[seg];
      } else {
        return null;
      }
    }
    return cur;
  }

  List<ContributedThemeDescriptor> listSkinPackages() =>
      _themes.where((t) => t.layer == 'skin-tokens').toList();

  List<ContributedThemeDescriptor> listVariantThemes({bool onlyEnabled = false}) => _themes
      .where((t) => t.layer != 'skin-tokens' && (!onlyEnabled || _enabledVariantKeys.contains(t.uniqueKey)))
      .toList();

  void setVariantThemeEnabled(String uniqueKey, bool enabled) {
    if (enabled) {
      _enabledVariantKeys.add(uniqueKey);
    } else {
      _enabledVariantKeys.remove(uniqueKey);
    }
  }

  void setMcpToolEnabled(String toolKey, bool enabled) {
    if (enabled) {
      _disabledMcpKeys.remove(toolKey);
    } else {
      _disabledMcpKeys.add(toolKey);
    }
  }

  List<ContributedMcpToolDescriptor> listMcpTools({bool onlyEnabled = true}) {
    return _mcpTools
        .where((m) => !onlyEnabled || !_disabledMcpKeys.contains('${m.providerId}::${m.name}'))
        .toList();
  }

  Map<String, dynamic> exportAssembly() => {
        'disabledSlots': _disabledSlotKeys.toList()..sort(),
        'slotOrder': Map<String, int>.from(_slotOrder),
        'enabledVariants': _enabledVariantKeys.toList()..sort(),
        'disabledMcp': _disabledMcpKeys.toList()..sort(),
        if (_activeHomeSurfaceKey != null) 'activeHomeSurface': _activeHomeSurfaceKey,
      };

  void importAssembly(Map<String, dynamic> raw) {
    _disabledSlotKeys.clear();
    _slotOrder.clear();
    _enabledVariantKeys.clear();
    _disabledMcpKeys.clear();
    if (raw.containsKey('activeHomeSurface')) {
      final rawHome = raw['activeHomeSurface'];
      final clean = rawHome is String ? rawHome.trim() : '';
      _activeHomeSurfaceKey = clean.isEmpty ? null : clean;
    }
    if (raw['disabledSlots'] is List) _disabledSlotKeys.addAll((raw['disabledSlots'] as List).map((e) => '$e'));
    if (raw['enabledVariants'] is List) _enabledVariantKeys.addAll((raw['enabledVariants'] as List).map((e) => '$e'));
    if (raw['disabledMcp'] is List) _disabledMcpKeys.addAll((raw['disabledMcp'] as List).map((e) => '$e'));
    if (raw['slotOrder'] is Map) {
      (raw['slotOrder'] as Map).forEach((k, v) {
        final n = int.tryParse('$v');
        if (n != null) _slotOrder['$k'] = n;
      });
    }
  }

  void clearAllForTest() {
    _slots.clear();
    _userMounts.clear();
    _themes.clear();
    _mcpTools.clear();
    _disabledSlotKeys.clear();
    _slotOrder.clear();
    _enabledVariantKeys.clear();
    _disabledMcpKeys.clear();
    _activeHomeSurfaceKey = null;
  }
}
