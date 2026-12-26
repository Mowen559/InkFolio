import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import 'contribution_registry.dart';
import 'slot_mount_models.dart';

/// 用户自定义插槽归属域（与 `SlotManageDomain` 一一对齐）
enum CustomSlotDomainKey {
  home('home', '主页'),
  sidebar('sidebar', '侧边栏'),
  videoPlayer('videoPlayer', '视频播放器'),
  audioPlayer('audioPlayer', '音频播放器'),
  mediaPipeline('mediaPipeline', '媒体管线');

  final String key;
  final String label;
  const CustomSlotDomainKey(this.key, this.label);

  static CustomSlotDomainKey fromKey(String? raw) {
    final clean = (raw ?? '').trim();
    for (final d in values) {
      if (d.key == clean) return d;
    }
    return CustomSlotDomainKey.home;
  }
}

/// 用户自定义插槽定义（统一命名空间 `custom.<name>`，零侵入内置宿主槽位）
class CustomSlotDefinition {
  static final RegExp idRegex =
      RegExp(r'^custom\.[a-zA-Z0-9][a-zA-Z0-9._-]{1,47}$');

  final String id;
  final String label;
  final CustomSlotDomainKey domain;
  final String description;
  final SlotPresentation presentation;
  final List<SlotCarrier> allowedCarriers;
  final bool enabled;
  final int createdAtMs;

  const CustomSlotDefinition({
    required this.id,
    required this.label,
    required this.domain,
    this.description = '',
    this.presentation = SlotPresentation.sidePanel,
    this.allowedCarriers = const [
      SlotCarrier.action,
      SlotCarrier.dsl,
      SlotCarrier.hiker,
      SlotCarrier.webBundle,
    ],
    this.enabled = true,
    this.createdAtMs = 0,
  });

  static String normalizeId(String rawInput) {
    var clean = rawInput.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '_');
    if (!clean.startsWith('custom.')) {
      clean = 'custom.$clean';
    }
    return clean;
  }

  static String? validateId(String rawId) {
    final id = rawId.trim();
    if (!idRegex.hasMatch(id)) {
      return '插槽 ID 格式无效：需符合 custom.<名称>（仅限字母/数字/./_/-，总长 8~55）';
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'domain': domain.key,
        'description': description,
        'presentation': presentation.key,
        'allowedCarriers': allowedCarriers.map((c) => c.key).toList(),
        'enabled': enabled,
        'createdAtMs': createdAtMs,
      };

  factory CustomSlotDefinition.fromJson(Map<String, dynamic> json) {
    final rawCarriers = json['allowedCarriers'];
    final parsedCarriers = rawCarriers is List
        ? rawCarriers
            .map((e) => SlotCarrier.fromKey(e?.toString()))
            .toSet()
            .toList()
        : SlotCarrier.values.toList();
    return CustomSlotDefinition(
      id: '${json['id'] ?? ''}'.trim(),
      label: '${json['label'] ?? ''}'.trim(),
      domain: CustomSlotDomainKey.fromKey(json['domain']?.toString()),
      description: '${json['description'] ?? ''}'.trim(),
      presentation: SlotPresentation.fromKey(json['presentation']?.toString()),
      allowedCarriers:
          parsedCarriers.isEmpty ? SlotCarrier.values.toList() : parsedCarriers,
      enabled: json['enabled'] != false,
      createdAtMs: int.tryParse('${json['createdAtMs'] ?? 0}') ?? 0,
    );
  }
}

/// 用户自定义插槽持久化仓库（`sys_user_custom_slots_v1`），实时同步微内核 `SlotAndExtensionRegistry`
class UserCustomSlotStore extends ChangeNotifier {
  UserCustomSlotStore._();
  static final UserCustomSlotStore instance = UserCustomSlotStore._();

  static const String storageKey = 'sys_user_custom_slots_v1';

  final List<CustomSlotDefinition> _slots = [];
  bool _loaded = false;

  List<CustomSlotDefinition> get slots => List.unmodifiable(_slots);

  List<CustomSlotDefinition> slotsForDomain(String domainKey) => _slots
      .where((s) => s.domain.key == domainKey)
      .toList(growable: false);

  CustomSlotDefinition? findById(String slotId) {
    for (final s in _slots) {
      if (s.id == slotId) return s;
    }
    return null;
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await AppDatabase.instance.getVar(storageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _slots
            ..clear()
            ..addAll(decoded
                .whereType<Map>()
                .map((m) =>
                    CustomSlotDefinition.fromJson(Map<String, dynamic>.from(m)))
                .where((d) =>
                    CustomSlotDefinition.validateId(d.id) == null &&
                    d.label.isNotEmpty));
        }
      }
    } catch (_) {}
    _syncToKernel();
  }

  void _syncToKernel() {
    ContributionRegistry.instance.extensions.setCustomSlotNames(
      _slots.where((s) => s.enabled).map((s) => s.id),
    );
    ContributionRegistry.instance.notifyContributionChanged();
  }

  Future<void> _persistAndSync() async {
    _syncToKernel();
    try {
      await AppDatabase.instance.putVar(
        storageKey,
        jsonEncode(_slots.map((s) => s.toJson()).toList()),
      );
    } catch (_) {}
    notifyListeners();
  }

  Future<void> upsertCustomSlot(CustomSlotDefinition def) async {
    final err = CustomSlotDefinition.validateId(def.id);
    if (err != null) throw FormatException(err);
    if (def.label.trim().isEmpty) {
      throw const FormatException('插槽名称不能为空');
    }
    await ensureLoaded();
    final idx = _slots.indexWhere((s) => s.id == def.id);
    if (idx >= 0) {
      _slots[idx] = def;
    } else {
      _slots.add(def);
    }
    await _persistAndSync();
  }

  Future<void> setEnabled(String slotId, bool enabled) async {
    await ensureLoaded();
    final idx = _slots.indexWhere((s) => s.id == slotId);
    if (idx < 0) return;
    final cur = _slots[idx];
    _slots[idx] = CustomSlotDefinition(
      id: cur.id,
      label: cur.label,
      domain: cur.domain,
      description: cur.description,
      presentation: cur.presentation,
      allowedCarriers: cur.allowedCarriers,
      enabled: enabled,
      createdAtMs: cur.createdAtMs,
    );
    await _persistAndSync();
  }

  /// 删除自定义插槽并级联清理挂载项（含孤立 webBundle 静态包目录）
  Future<void> removeCustomSlot(String slotId) async {
    await ensureLoaded();
    final before = _slots.length;
    _slots.removeWhere((s) => s.id == slotId);
    if (_slots.length == before) return;
    await UserSlotMountStore.instance.removeBySlot(slotId);
    await _persistAndSync();
  }

  @visibleForTesting
  void resetForTest() {
    _slots.clear();
    _loaded = false;
    _syncToKernel();
  }
}
