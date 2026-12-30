import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../database/app_database.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';
import 'contribution_models.dart';
import 'contribution_registry.dart';
import 'custom_slot_models.dart';
import 'web_bundle_static_server.dart';

/// 通用插槽统一载体类型
enum SlotCarrier {
  action('action', '轻动作'),
  dsl('dsl', 'DSL 小程序'),
  hiker('hiker', '海阔规则'),
  webBundle('webBundle', '编译前端包');

  final String key;
  final String label;
  const SlotCarrier(this.key, this.label);

  static SlotCarrier fromKey(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    for (final c in values) {
      if (c.key.toLowerCase() == clean) return c;
    }
    return SlotCarrier.action;
  }
}

/// 通用插槽呈现样式（播放器域支持侧边分屏/弹窗/弹幕浮窗；侧栏域支持二级面板/全屏页面）
enum SlotPresentation {
  sidePanel('sidePanel', '侧边分屏'),
  modal('modal', '居中弹窗'),
  danmakuBar('danmakuBar', '弹幕式浮窗'),
  page('page', '全屏页面'),
  directAction('directAction', '直接按钮（无弹窗）');

  final String key;
  final String label;
  const SlotPresentation(this.key, this.label);

  static SlotPresentation fromKey(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    if (clean == 'fullscreen') return SlotPresentation.page;
    for (final p in values) {
      if (p.key.toLowerCase() == clean) return p;
    }
    return SlotPresentation.sidePanel;
  }
}

/// 宿主与用户手动钉选的插槽挂载描述（双轨注册中的用户轨，零改动原规则）
class SlotMountDescriptor {
  final String id;
  final String providerId;
  final String slot;
  final SlotCarrier carrier;
  final String label;
  final String? icon;
  final int order;
  final String? when;
  final String source;
  final Map<String, dynamic> target;
  final List<String> permissions;
  final SlotPresentation presentation;

  const SlotMountDescriptor({
    required this.id,
    required this.providerId,
    required this.slot,
    required this.carrier,
    required this.label,
    this.icon,
    this.order = 100,
    this.when,
    this.source = 'user',
    this.target = const {},
    this.permissions = const [],
    this.presentation = SlotPresentation.sidePanel,
  });

  String get uniqueKey => '$providerId::$id';

  Map<String, dynamic> toJson() => {
        'id': id,
        'providerId': providerId,
        'slot': slot,
        'carrier': carrier.key,
        'label': label,
        if (icon != null && icon!.isNotEmpty) 'icon': icon,
        'order': order,
        if (when != null && when!.isNotEmpty) 'when': when,
        'source': source,
        'target': target,
        'permissions': permissions,
        'presentation': presentation.key,
      };

  factory SlotMountDescriptor.fromJson(Map<String, dynamic> json) => SlotMountDescriptor(
        id: '${json['id'] ?? ''}'.trim(),
        providerId: '${json['providerId'] ?? ''}'.trim(),
        slot: '${json['slot'] ?? ''}'.trim(),
        carrier: SlotCarrier.fromKey(json['carrier']?.toString()),
        label: '${json['label'] ?? ''}'.trim(),
        icon: json['icon']?.toString(),
        order: int.tryParse('${json['order'] ?? 100}') ?? 100,
        when: json['when']?.toString(),
        source: '${json['source'] ?? 'user'}'.trim(),
        target: json['target'] is Map ? Map<String, dynamic>.from(json['target'] as Map) : const {},
        permissions: json['permissions'] is List
            ? (json['permissions'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList()
            : const [],
        presentation: SlotPresentation.fromKey(json['presentation']?.toString()),
      );

  ContributedSlotDescriptor toDescriptor() => ContributedSlotDescriptor(
        id: id,
        providerId: providerId,
        slot: slot,
        label: label,
        icon: icon,
        when: when,
        order: order,
        entryPage: target['entryPage']?.toString(),
        actions: target['actions'] is List
            ? (target['actions'] as List)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : const [],
        action: target['action'] is Map
            ? Map<String, dynamic>.from(target['action'] as Map)
            : null,
        carrier: carrier.key,
        source: source,
        target: target,
        permissions: permissions,
        presentation: presentation.key,
      );
}

/// 用户主动挂载插槽持久化仓库（`sys_user_slot_mounts_v1`），实时同步微内核 `SlotAndExtensionRegistry`
class UserSlotMountStore extends ChangeNotifier {
  UserSlotMountStore._();
  static final UserSlotMountStore instance = UserSlotMountStore._();

  static const String storageKey = 'sys_user_slot_mounts_v1';
  static const String assemblyStorageKey = 'sys_slot_assembly_v1';

  final List<SlotMountDescriptor> _mounts = [];
  bool _loaded = false;
  Future<void>? _loadFuture;

  List<SlotMountDescriptor> get mounts => List.unmodifiable(_mounts);

  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loadFuture ??= _loadInternal();
  }

  /// 标记测试环境下已完成加载，防止后台 `AppDatabase` 未就绪导致挂起
  @visibleForTesting
  void markLoadedForTest() {
    _loaded = true;
    _loadFuture = null;
  }

  Future<void> _loadInternal() async {
    try {
      await UserCustomSlotStore.instance.ensureLoaded();
      final raw = await AppDatabase.instance.getVar(storageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _mounts
            ..clear()
            ..addAll(decoded
                .whereType<Map>()
                .map((m) => SlotMountDescriptor.fromJson(Map<String, dynamic>.from(m)))
                .where((d) =>
                    d.id.isNotEmpty &&
                    d.providerId.isNotEmpty &&
                    ContributionRegistry.instance.extensions.acceptsSlotName(d.slot)));
        }
      }
      final rawAsm = await AppDatabase.instance.getVar(assemblyStorageKey);
      if (rawAsm != null && rawAsm.trim().isNotEmpty) {
        final decodedAsm = jsonDecode(rawAsm);
        if (decodedAsm is Map) {
          ContributionRegistry.instance.extensions
              .importAssembly(Map<String, dynamic>.from(decodedAsm));
        }
      }
      _loaded = true;
    } catch (_) {
      _loaded = true;
    } finally {
      _loadFuture = null;
    }
    _syncToKernel();
  }

  /// 持久化启用/禁用与自定义排序状态（作者轨 + 用户轨共用）
  Future<void> saveAssemblyState() async {
    ContributionRegistry.instance.notifyContributionChanged();
    try {
      await AppDatabase.instance.putVar(
        assemblyStorageKey,
        jsonEncode(ContributionRegistry.instance.extensions.exportAssembly()),
      );
      await ContributionRegistry.instance.savePersistedPreferences();
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setSlotEnabled(String uniqueKey, bool enabled) async {
    await ensureLoaded();
    ContributionRegistry.instance.extensions.setSlotEnabled(uniqueKey, enabled);
    await saveAssemblyState();
  }

  /// 自定义插槽展示图标并持久化（传空/null 恢复作者默认）
  Future<void> setSlotIconOverride(String uniqueKey, String? icon) async {
    await ensureLoaded();
    ContributionRegistry.instance.extensions.setSlotIconOverride(uniqueKey, icon);
    await saveAssemblyState();
  }

  /// 绑定或清空插槽快捷键并持久化（冲突键传 `clearConflictKey` 可一并替换）
  Future<void> setSlotShortcut(
    String uniqueKey,
    String? shortcut, {
    String? clearConflictKey,
  }) async {
    await ensureLoaded();
    final ext = ContributionRegistry.instance.extensions;
    if (clearConflictKey != null && clearConflictKey != uniqueKey) {
      ext.setSlotShortcut(clearConflictKey, null);
    }
    ext.setSlotShortcut(uniqueKey, shortcut);
    await saveAssemblyState();
  }

  /// 同时更新插槽图标覆盖与快捷键并一次性落盘
  Future<void> setSlotAppearance(
    String uniqueKey, {
    String? icon,
    String? shortcut,
    String? clearConflictKey,
  }) async {
    await ensureLoaded();
    final ext = ContributionRegistry.instance.extensions;
    ext.setSlotIconOverride(uniqueKey, icon);
    if (clearConflictKey != null && clearConflictKey != uniqueKey) {
      ext.setSlotShortcut(clearConflictKey, null);
    }
    ext.setSlotShortcut(uniqueKey, shortcut);
    await saveAssemblyState();
  }

  /// 恢复浏览器开发者工具默认切换键（`F12`）
  Future<void> resetBrowserDevToolsShortcut() async {
    await ensureLoaded();
    ContributionRegistry.instance.extensions.resetBrowserDevToolsShortcut();
    await saveAssemblyState();
  }

  /// 设定唯一默认主页（`home.surface` 单选互斥；传 `null` 恢复系统默认）
  Future<void> setActiveHomeSurface(String? uniqueKey) async {
    await ensureLoaded();
    ContributionRegistry.instance.extensions.setActiveHomeSurface(uniqueKey);
    await saveAssemblyState();
  }

  /// 设定唯一音频播放背景皮肤（`player.background` 单选互斥；传 `null` 恢复默认纯净背景）
  Future<void> setActiveAudioBackground(String? uniqueKey) async {
    await ensureLoaded();
    ContributionRegistry.instance.extensions.setActiveAudioBackground(uniqueKey);
    await saveAssemblyState();
  }

  Future<void> moveSlotItem(
    String slotName,
    List<ContributedSlotDescriptor> currentItems,
    int fromIndex,
    int toIndex,
  ) async {
    if (toIndex < 0 || toIndex >= currentItems.length || fromIndex == toIndex) return;
    await ensureLoaded();
    final ordered = currentItems.map((e) => e.uniqueKey).toList();
    final moved = ordered.removeAt(fromIndex);
    ordered.insert(toIndex, moved);
    ContributionRegistry.instance.extensions.setSlotOrder(ordered);
    await saveAssemblyState();
  }

  Future<void> _persistAndSync() async {
    _syncToKernel();
    try {
      await AppDatabase.instance.putVar(storageKey, jsonEncode(_mounts.map((m) => m.toJson()).toList()));
    } catch (_) {}
    notifyListeners();
  }

  void _syncToKernel() {
    ContributionRegistry.instance.extensions.setUserMounts(
      _mounts.map((m) => m.toDescriptor()).toList(),
    );
    ContributionRegistry.instance.notifyContributionChanged();
  }

  void _validateMountTarget(SlotMountDescriptor mount) {
    if (!ContributionRegistry.instance.extensions.acceptsSlotName(mount.slot)) {
      throw FormatException('非法插槽名称: ${mount.slot}');
    }
    if (mount.slot.startsWith('custom.')) {
      final customDef = UserCustomSlotStore.instance.findById(mount.slot);
      if (customDef != null && !customDef.allowedCarriers.contains(mount.carrier)) {
        throw FormatException('插槽 ${mount.slot} 不允许挂载载体 ${mount.carrier.label}');
      }
    }
  }

  Future<void> upsertMount(SlotMountDescriptor mount) async {
    await ensureLoaded();
    _validateMountTarget(mount);
    _mounts.removeWhere((m) => m.uniqueKey == mount.uniqueKey);
    _mounts.add(mount);
    _mounts.sort((a, b) => a.order.compareTo(b.order));
    await _persistAndSync();
  }

  /// 原子替换全部用户挂载（用于方案回滚），同步持久化至 `sys_user_slot_mounts_v1` 防重启复活
  Future<void> replaceAllMounts(List<SlotMountDescriptor> nextMounts) async {
    await ensureLoaded();
    _mounts
      ..clear()
      ..addAll(nextMounts.where((m) =>
          m.id.isNotEmpty &&
          m.providerId.isNotEmpty &&
          ContributionRegistry.instance.extensions.acceptsSlotName(m.slot)));
    _mounts.sort((a, b) => a.order.compareTo(b.order));
    await _persistAndSync();
  }

  /// 全量校验后原子替换某前端包（`source == 'bundle'`）声明的挂载，自动清理升级废弃的旧槽位
  Future<void> replaceBundleMounts({
    required String providerId,
    required List<SlotMountDescriptor> nextMounts,
  }) async {
    await ensureLoaded();
    for (final m in nextMounts) {
      _validateMountTarget(m);
    }
    await ensureLoaded();
    final removed = _mounts
        .where((m) => m.providerId == providerId && m.source == 'bundle')
        .toList();
    _mounts.removeWhere((m) => m.providerId == providerId && m.source == 'bundle');
    final nextKeys = nextMounts.map((m) => m.uniqueKey).toSet();
    _mounts.removeWhere((m) => nextKeys.contains(m.uniqueKey));
    _mounts.addAll(nextMounts);
    _mounts.sort((a, b) => a.order.compareTo(b.order));
    _syncToKernel();
    await _pruneAndPersistAfterRemoval(removed);
  }

  Future<void> _pruneAndPersistAfterRemoval(List<SlotMountDescriptor> removed) async {
    final ext = ContributionRegistry.instance.extensions;
    final prevHome = ext.activeHomeSurfaceKey;
    final prevBg = ext.activeAudioBackgroundKey;
    ext.pruneMissingActiveKeys();
    final activeChanged =
        ext.activeHomeSurfaceKey != prevHome || ext.activeAudioBackgroundKey != prevBg;
    try {
      await AppDatabase.instance.putVar(storageKey, jsonEncode(_mounts.map((m) => m.toJson()).toList()));
    } catch (_) {}
    if (activeChanged) {
      await saveAssemblyState();
    } else {
      notifyListeners();
    }
    await _cleanupOrphanedBundles(removed);
  }

  Future<void> removeMount(String uniqueKey) async {
    await ensureLoaded();
    final removed = _mounts.where((m) => m.uniqueKey == uniqueKey).toList();
    if (removed.isEmpty) return;
    _mounts.removeWhere((m) => m.uniqueKey == uniqueKey);
    _syncToKernel();
    await _pruneAndPersistAfterRemoval(removed);
  }

  Future<void> removeByProvider(String providerId) async {
    await ensureLoaded();
    final removed = _mounts.where((m) => m.providerId == providerId).toList();
    if (removed.isEmpty) return;
    _mounts.removeWhere((m) => m.providerId == providerId);
    _syncToKernel();
    await _pruneAndPersistAfterRemoval(removed);
  }

  Future<void> removeBySlot(String slotName) async {
    await ensureLoaded();
    final removed = _mounts.where((m) => m.slot == slotName).toList();
    if (removed.isEmpty) return;
    _mounts.removeWhere((m) => m.slot == slotName);
    _syncToKernel();
    await _pruneAndPersistAfterRemoval(removed);
  }

  Future<void> _cleanupOrphanedBundles(List<SlotMountDescriptor> removed) async {
    for (final m in removed) {
      if (m.carrier != SlotCarrier.webBundle) continue;
      final bundlePath = '${m.target['bundlePath'] ?? ''}'.trim();
      if (bundlePath.isEmpty) continue;
      final stillReferenced = _mounts.any((other) =>
          other.carrier == SlotCarrier.webBundle &&
          p.normalize('${other.target['bundlePath'] ?? ''}'.trim()) ==
              p.normalize(bundlePath));
      if (!stillReferenced) {
        await cleanupUnreferencedBundleDir(bundlePath);
      }
    }
  }

  /// 安全清理无引用的 `slot_bundles/<id>` 目录，严禁越界删除其他路径
  static Future<bool> cleanupUnreferencedBundleDir(
    String bundlePath, {
    Directory? bundlesRootOverride,
  }) async {
    final normTarget = p.normalize(bundlePath.trim());
    if (normTarget.isEmpty) return false;
    final rootBase = bundlesRootOverride?.path ??
        p.join(
          EngineFileSystemBridge.persistentRootDirectory ??
              Directory.systemTemp.path,
          'slot_bundles',
        );
    final normRoot = p.normalize(rootBase);
    if (!p.isWithin(normRoot, normTarget)) return false;
    final dir = Directory(normTarget);
    await WebBundleStaticServer.instance.unmountBundle(dir);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
      return true;
    }
    return false;
  }

  Future<void> reorderSlot(String slotName, List<String> orderedKeys) async {
    await ensureLoaded();
    final orderMap = {for (var i = 0; i < orderedKeys.length; i++) orderedKeys[i]: i * 10};
    for (var i = 0; i < _mounts.length; i++) {
      final cur = _mounts[i];
      if (cur.slot == slotName && orderMap.containsKey(cur.uniqueKey)) {
        _mounts[i] = SlotMountDescriptor(
          id: cur.id,
          providerId: cur.providerId,
          slot: cur.slot,
          carrier: cur.carrier,
          label: cur.label,
          icon: cur.icon,
          order: orderMap[cur.uniqueKey]!,
          when: cur.when,
          source: cur.source,
          target: cur.target,
          permissions: cur.permissions,
          presentation: cur.presentation,
        );
      }
    }
    ContributionRegistry.instance.extensions.setSlotOrder(orderedKeys);
    await _persistAndSync();
  }

  @visibleForTesting
  void resetForTest() {
    _mounts.clear();
    _loaded = false;
    _loadFuture = null;
    _syncToKernel();
  }
}
