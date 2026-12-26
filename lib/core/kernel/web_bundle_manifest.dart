import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'contribution_registry.dart';
import 'slot_registry.dart';

class WebBundleSlotDeclaration {
  final String slot;
  final String label;
  final String? icon;
  final int preferredWidth;

  const WebBundleSlotDeclaration({
    required this.slot,
    required this.label,
    this.icon,
    this.preferredWidth = 320,
  });

  factory WebBundleSlotDeclaration.fromJson(Map<String, dynamic> json) => WebBundleSlotDeclaration(
        slot: '${json['slot'] ?? ''}'.trim(),
        label: '${json['label'] ?? ''}'.trim(),
        icon: json['icon']?.toString(),
        preferredWidth: int.tryParse('${json['preferredWidth'] ?? 320}') ?? 320,
      );
}

/// 用户自编译静态前端包清单（`mohai-slot.json`）解析、校验与安全解包器
class WebBundleManifest {
  static const String manifestFileName = 'mohai-slot.json';
  static const Set<String> forbiddenNativeExts = {'.dll', '.so', '.dylib', '.exe', '.bat', '.cmd', '.sh'};
  static const Set<String> allowedPermissions = {
    'player.read',
    'player.control',
    'player.capture',
    'player.configure',
    'storage.isolated',
    'net.request',
    'host.openUrl',
    'host.toast',
    'role.invoke',
    'host.navigate',
  };

  final int schemaVersion;
  final String id;
  final String name;
  final String version;
  final String entryHtml;
  final List<WebBundleSlotDeclaration> slots;
  final List<String> permissions;

  const WebBundleManifest({
    required this.schemaVersion,
    required this.id,
    required this.name,
    required this.version,
    required this.entryHtml,
    required this.slots,
    this.permissions = const [],
  });

  /// 校验包内相对路径安全（严禁绝对路径、`..` 穿越与原生可执行二进制）
  static String? validateRelativePath(String raw) {
    final norm = raw.replaceAll('\\', '/').trim();
    if (norm.isEmpty) return '文件路径不能为空';
    if (norm.startsWith('/') || RegExp(r'^[a-zA-Z]:').hasMatch(norm)) return '不允许绝对路径: $raw';
    if (norm.split('/').any((seg) => seg == '..')) return '不允许路径穿越 (..): $raw';
    final ext = p.extension(norm).toLowerCase();
    if (forbiddenNativeExts.contains(ext)) return '出于跨端安全红线，禁止包含原生可执行/动态库文件: $raw';
    return null;
  }

  static ({WebBundleManifest? manifest, List<String> errors}) parseAndValidate(String rawJson) {
    final errors = <String>[];
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (e) {
      return (manifest: null, errors: ['mohai-slot.json JSON 解析失败: $e']);
    }
    if (decoded is! Map) {
      return (manifest: null, errors: ['mohai-slot.json 根节点必须为 JSON 对象']);
    }
    final map = Map<String, dynamic>.from(decoded);
    final id = '${map['id'] ?? ''}'.trim();
    final name = '${map['name'] ?? ''}'.trim();
    final version = '${map['version'] ?? '1.0.0'}'.trim();
    final entryHtml = '${map['entryHtml'] ?? 'index.html'}'.trim();

    if (id.isEmpty || !RegExp(r'^[a-zA-Z0-9._-]+$').hasMatch(id)) {
      errors.add('id 非法或为空（仅允许字母/数字/./_/-）');
    }
    if (name.isEmpty) errors.add('name 不能为空');
    final entryErr = validateRelativePath(entryHtml);
    if (entryErr != null) errors.add('entryHtml 无效: $entryErr');

    final slots = <WebBundleSlotDeclaration>[];
    if (map['slots'] is List) {
      for (final item in map['slots'] as List) {
        if (item is! Map) continue;
        final decl = WebBundleSlotDeclaration.fromJson(Map<String, dynamic>.from(item));
        if (!ContributionRegistry.instance.extensions.acceptsSlotName(decl.slot) &&
            !SlotAndExtensionRegistry.isValidSlotName(decl.slot)) {
          errors.add('未知或非法插槽名: ${decl.slot}');
        } else {
          slots.add(decl);
        }
      }
    }
    if (slots.isEmpty) errors.add('slots 至少需要声明 1 个合法目标插槽');

    final permissions = <String>[];
    if (map['permissions'] is List) {
      for (final perm in map['permissions'] as List) {
        final clean = '$perm'.trim();
        if (clean.isEmpty) continue;
        if (!allowedPermissions.contains(clean)) {
          errors.add('未注册的权限声明: $clean');
        } else {
          permissions.add(clean);
        }
      }
    }

    if (errors.isNotEmpty) return (manifest: null, errors: errors);
    return (
      manifest: WebBundleManifest(
        schemaVersion: int.tryParse('${map['schemaVersion'] ?? 1}') ?? 1,
        id: id,
        name: name,
        version: version,
        entryHtml: entryHtml.replaceAll('\\', '/'),
        slots: slots,
        permissions: permissions,
      ),
      errors: const [],
    );
  }

  /// 安全解压用户编译的 `.zip` 前端包至目标沙箱目录（拒绝穿越与原生二进制）
  static Future<({WebBundleManifest? manifest, Directory? rootDir, List<String> errors})>
      extractZipSafely({
    required File zipFile,
    required Directory bundlesRoot,
  }) async {
    final bytes = await zipFile.readAsBytes();
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (e) {
      return (manifest: null, rootDir: null, errors: ['压缩包解压失败: $e']);
    }

    String? manifestText;
    for (final f in archive.files) {
      if (!f.isFile) continue;
      final err = validateRelativePath(f.name);
      if (err != null) {
        return (manifest: null, rootDir: null, errors: [err]);
      }
      final norm = f.name.replaceAll('\\', '/');
      if (norm == manifestFileName) {
        manifestText = utf8.decode(f.content as List<int>);
      }
    }
    if (manifestText == null) {
      return (manifest: null, rootDir: null, errors: ['压缩包根目录缺少 $manifestFileName 清单文件']);
    }
    final parsed = parseAndValidate(manifestText);
    if (parsed.manifest == null) {
      return (manifest: null, rootDir: null, errors: parsed.errors);
    }

    final dest = Directory(p.join(bundlesRoot.path, parsed.manifest!.id));
    if (await dest.exists()) await dest.delete(recursive: true);
    await dest.create(recursive: true);

    for (final f in archive.files) {
      if (!f.isFile) continue;
      final norm = f.name.replaceAll('\\', '/');
      final out = File(p.join(dest.path, norm.replaceAll('/', Platform.pathSeparator)));
      await out.parent.create(recursive: true);
      await out.writeAsBytes(f.content as List<int>, flush: true);
    }
    return (manifest: parsed.manifest, rootDir: dest, errors: const <String>[]);
  }
}
