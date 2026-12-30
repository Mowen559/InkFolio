import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../engine/bridge/engine_filesystem_bridge.dart';
import 'slot_mount_models.dart';
import 'web_bundle_manifest.dart';

/// 已导入本地磁盘或已挂载的 WebBundle 前端包摘要（供插槽自由挂载弹窗复用）
class InstalledWebBundleInfo {
  final String providerId;
  final String name;
  final String entryHtml;
  final String bundlePath;
  final List<String> permissions;
  final List<String> declaredSlots;
  final String? icon;

  const InstalledWebBundleInfo({
    required this.providerId,
    required this.name,
    required this.entryHtml,
    required this.bundlePath,
    this.permissions = const [],
    this.declaredSlots = const [],
    this.icon,
  });
}

/// 合并已挂载记录与磁盘 `slot_bundles/` 目录，枚举全部可自由挂载的 WebBundle 包（排除纯字体包）
Future<List<InstalledWebBundleInfo>> listAvailableWebBundles() async {
  await UserSlotMountStore.instance.ensureLoaded();
  final byId = <String, InstalledWebBundleInfo>{};
  for (final m in UserSlotMountStore.instance.mounts) {
    if (m.carrier != SlotCarrier.webBundle) continue;
    final bundlePath = '${m.target['bundlePath'] ?? ''}'.trim();
    if (bundlePath.isEmpty || byId.containsKey(m.providerId)) continue;
    byId[m.providerId] = InstalledWebBundleInfo(
      providerId: m.providerId,
      name: m.label.isNotEmpty ? m.label : m.providerId,
      entryHtml: '${m.target['entryHtml'] ?? 'index.html'}'.trim(),
      bundlePath: bundlePath,
      permissions: m.permissions,
      declaredSlots: [m.slot],
      icon: m.icon,
    );
  }
  final root = EngineFileSystemBridge.persistentRootDirectory;
  if (root != null && root.trim().isNotEmpty) {
    final bundlesDir = Directory(p.join(root, 'slot_bundles'));
    if (await bundlesDir.exists()) {
      await for (final ent in bundlesDir.list(followLinks: false)) {
        if (ent is! Directory) continue;
        final mfFile = File(p.join(ent.path, WebBundleManifest.manifestFileName));
        if (!await mfFile.exists()) continue;
        try {
          final raw = await mfFile.readAsString();
          final parsed = WebBundleManifest.parseAndValidate(raw);
          final mf = parsed.manifest;
          if (mf == null || mf.isFontBundle) continue;
          byId[mf.id] = InstalledWebBundleInfo(
            providerId: mf.id,
            name: mf.name,
            entryHtml: mf.entryHtml,
            bundlePath: ent.path,
            permissions: mf.permissions,
            declaredSlots: mf.slots.map((s) => s.slot).toList(),
            icon: mf.slots.isNotEmpty ? mf.slots.first.icon : null,
          );
        } catch (_) {
          try {
            final map = jsonDecode(await mfFile.readAsString());
            if (map is Map && '${map['kind'] ?? 'slot'}' != 'font') {
              final id = '${map['id'] ?? p.basename(ent.path)}'.trim();
              byId.putIfAbsent(
                id,
                () => InstalledWebBundleInfo(
                  providerId: id,
                  name: '${map['name'] ?? id}'.trim(),
                  entryHtml: '${map['entryHtml'] ?? 'index.html'}'.trim(),
                  bundlePath: ent.path,
                ),
              );
            }
          } catch (_) {}
        }
      }
    }
  }
  final list = byId.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  return list;
}

/// 将已挂载的插槽（尤其是 `webBundle` 前端包）安全移动或复制到新目标槽位与呈现样式。
/// 先写入新挂载再移除旧挂载，确保 `_cleanupOrphanedBundles` 不会误删磁盘包目录。
Future<void> relocateOrCopySlotMount({
  required SlotMountDescriptor existing,
  required String targetSlot,
  required SlotPresentation presentation,
  required String? whenExpr,
  required String label,
  required bool moveInsteadOfCopy,
}) async {
  await UserSlotMountStore.instance.ensureLoaded();
  final nextId = moveInsteadOfCopy
      ? 'pin_${targetSlot.replaceAll('.', '_')}_${DateTime.now().millisecondsSinceEpoch}'
      : 'pin_copy_${DateTime.now().millisecondsSinceEpoch}';
  final nextMount = SlotMountDescriptor(
    id: nextId,
    providerId: existing.providerId,
    slot: targetSlot,
    carrier: existing.carrier,
    label: label.trim().isNotEmpty ? label.trim() : existing.label,
    icon: existing.icon,
    order: existing.order,
    when: whenExpr,
    source: 'user',
    target: Map<String, dynamic>.from(existing.target),
    permissions: List<String>.from(existing.permissions),
    presentation: presentation,
  );
  await UserSlotMountStore.instance.upsertMount(nextMount);
  if (moveInsteadOfCopy && existing.uniqueKey != nextMount.uniqueKey) {
    await UserSlotMountStore.instance.removeMount(existing.uniqueKey);
  }
}
