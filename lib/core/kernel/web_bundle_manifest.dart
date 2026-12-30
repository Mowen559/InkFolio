import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'bridge_namespace_registry.dart';
import 'contribution_registry.dart';
import 'slot_registry.dart';
import 'web_bundle_font_manifest.dart';

export 'web_bundle_font_manifest.dart'
    show kMohaiHostApiVersion, WebBundleCompatibility, WebBundleFontFace, WebBundleFontManifestHelper;

class WebBundleSlotDeclaration {
  static const Set<String> allowedPresentations = {
    'sidePanel',
    'modal',
    'danmakuBar',
    'page',
    'directAction',
  };

  final String slot;
  final String label;
  final String? icon;
  final String? presentation;
  final int preferredWidth;
  final int? preferredHeight;
  final String? when;
  final List<Map<String, dynamic>> actions;

  const WebBundleSlotDeclaration({
    required this.slot,
    required this.label,
    this.icon,
    this.presentation,
    this.preferredWidth = 360,
    this.preferredHeight,
    this.when,
    this.actions = const [],
  });

  bool get isPureDirectAction =>
      presentation == 'directAction' && actions.isNotEmpty;

  factory WebBundleSlotDeclaration.fromJson(Map<String, dynamic> json) {
    final rawPres = json['presentation']?.toString().trim();
    final pres = (rawPres != null && allowedPresentations.contains(rawPres)) ? rawPres : null;
    final rawHeight = int.tryParse('${json['preferredHeight'] ?? ''}');
    final rawWhen = json['when']?.toString().trim();
    final rawActions = json['actions'] is List
        ? (json['actions'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : const <Map<String, dynamic>>[];
    return WebBundleSlotDeclaration(
      slot: '${json['slot'] ?? ''}'.trim(),
      label: '${json['label'] ?? ''}'.trim(),
      icon: json['icon']?.toString(),
      presentation: pres,
      preferredWidth: (int.tryParse('${json['preferredWidth'] ?? 360}') ?? 360).clamp(200, 960),
      preferredHeight: (rawHeight != null && rawHeight > 0) ? rawHeight.clamp(60, 820) : null,
      when: (rawWhen != null && rawWhen.isNotEmpty) ? rawWhen : null,
      actions: rawActions,
    );
  }
}

/// 用户自编译静态前端包 / 纯字体包清单（`mohai-slot.json`）解析、校验与安全解包器
class WebBundleManifest {
  static const String manifestFileName = 'mohai-slot.json';
  static const Set<String> forbiddenNativeExts = {'.dll', '.so', '.dylib', '.exe', '.bat', '.cmd', '.sh'};
  static const Set<String> allowedKinds = {'slot', 'font'};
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
    'browser.debug',
    'proxy.manage',
    'subtitle.transform',
  };

  final int schemaVersion;
  final String kind;
  final String id;
  final String name;
  final String version;
  final String entryHtml;
  final List<WebBundleSlotDeclaration> slots;
  final List<String> permissions;
  final WebBundleCompatibility compatibility;
  final bool inheritHostTheme;
  final bool hotReloadable;
  final List<String> compactSheets;
  final List<WebBundleFontFace> fonts;
  final Map<String, String> files;

  const WebBundleManifest({
    required this.schemaVersion,
    this.kind = 'slot',
    required this.id,
    required this.name,
    required this.version,
    required this.entryHtml,
    required this.slots,
    this.permissions = const [],
    this.compatibility = const WebBundleCompatibility(),
    this.inheritHostTheme = false,
    this.hotReloadable = true,
    this.compactSheets = const [],
    this.fonts = const [],
    this.files = const {},
  });

  bool get isFontBundle => kind == 'font';

  /// 指定插槽/路由是否请求紧凑弹窗高度
  bool isCompactSheet(String routeOrSlot) {
    final target = routeOrSlot.trim();
    return target.isNotEmpty && compactSheets.contains(target);
  }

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

  /// 校验兼容性（支持在测试或 Electron/Flutter 宿主运行时传入不同平台与命名空间）
  List<String> validateCompatibility({
    int hostApiVersion = kMohaiHostApiVersion,
    String? currentPlatform,
    Iterable<String>? availableNamespaces,
  }) =>
      compatibility.validateAgainstHost(
        hostApiVersion: hostApiVersion,
        currentPlatform: currentPlatform,
        availableNamespaces: availableNamespaces ?? BridgeNamespaceRegistry.instance.registeredNamespaces,
      );

  static ({WebBundleManifest? manifest, List<String> errors}) parseAndValidate(
    String rawJson, {
    bool checkCompatibility = false,
    String? currentPlatform,
    Iterable<String>? availableNamespaces,
  }) {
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
    final kind = '${map['kind'] ?? 'slot'}'.trim().toLowerCase();
    if (!allowedKinds.contains(kind)) {
      errors.add('未知插件包类型 kind: "$kind"（仅支持 slot / font）');
    }
    final id = '${map['id'] ?? ''}'.trim();
    final name = '${map['name'] ?? ''}'.trim();
    final version = '${map['version'] ?? '1.0.0'}'.trim();
    final rawEntry = map['entryHtml']?.toString().trim() ?? '';
    final entryHtml = kind == 'font' ? '' : (rawEntry.isEmpty ? 'index.html' : rawEntry);

    if (id.isEmpty || !RegExp(r'^[a-zA-Z0-9._-]+$').hasMatch(id)) {
      errors.add('id 非法或为空（仅允许字母/数字/./_/-）');
    }
    if (name.isEmpty) errors.add('name 不能为空');
    if (kind != 'font') {
      final entryErr = validateRelativePath(entryHtml);
      if (entryErr != null) errors.add('entryHtml 无效: $entryErr');
    }

    final slots = <WebBundleSlotDeclaration>[];
    if (map['slots'] is List) {
      for (final item in map['slots'] as List) {
        if (item is! Map) continue;
        final itemMap = Map<String, dynamic>.from(item);
        final rawPres = itemMap['presentation']?.toString().trim();
        if (rawPres != null &&
            rawPres.isNotEmpty &&
            !WebBundleSlotDeclaration.allowedPresentations.contains(rawPres)) {
          errors.add('未知的默认出现样式 presentation: $rawPres');
          continue;
        }
        final decl = WebBundleSlotDeclaration.fromJson(itemMap);
        if (!ContributionRegistry.instance.extensions.acceptsSlotName(decl.slot) &&
            !SlotAndExtensionRegistry.isValidSlotName(decl.slot)) {
          errors.add('未知或非法插槽名: ${decl.slot}');
        } else {
          slots.add(decl);
        }
      }
    }
    if (kind != 'font' && slots.isEmpty) {
      errors.add('slots 至少需要声明 1 个合法目标插槽');
    }

    final permissions = <String>[];
    if (map['permissions'] is List) {
      for (final perm in map['permissions'] as List) {
        final clean = '$perm'.trim();
        if (clean.isEmpty) continue;
        if (!allowedPermissions.contains(clean) && !BridgeNamespaceRegistry.instance.isAllowedPermission(clean)) {
          errors.add('未注册的权限声明: $clean');
        } else {
          permissions.add(clean);
        }
      }
    }

    final invRes = WebBundleFontManifestHelper.parseFileInventory(
      map['files'],
      manifestFileName,
      validateRelativePath: validateRelativePath,
    );
    errors.addAll(invRes.errors);

    final fontRes = WebBundleFontManifestHelper.parseFonts(
      map['fonts'],
      required: kind == 'font',
      fileInventory: invRes.files.isEmpty ? null : invRes.files,
      validateRelativePath: validateRelativePath,
    );
    errors.addAll(fontRes.errors);

    final compatibility = WebBundleCompatibility.fromJson(map['compatibility']);
    final compactSheets = (map['compactSheets'] is List)
        ? (map['compactSheets'] as List).map((e) => '$e'.trim()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    final inheritHostTheme = map['inheritHostTheme'] == true;
    final hotReloadable = map.containsKey('hotReloadable') ? map['hotReloadable'] == true : true;

    if (checkCompatibility) {
      errors.addAll(compatibility.validateAgainstHost(
        currentPlatform: currentPlatform,
        availableNamespaces: availableNamespaces ?? BridgeNamespaceRegistry.instance.registeredNamespaces,
      ));
    }

    if (errors.isNotEmpty) return (manifest: null, errors: errors);
    return (
      manifest: WebBundleManifest(
        schemaVersion: int.tryParse('${map['schemaVersion'] ?? 1}') ?? 1,
        kind: kind,
        id: id,
        name: name,
        version: version,
        entryHtml: entryHtml.replaceAll('\\', '/'),
        slots: slots,
        permissions: permissions,
        compatibility: compatibility,
        inheritHostTheme: inheritHostTheme,
        hotReloadable: hotReloadable,
        compactSheets: compactSheets,
        fonts: fontRes.fonts,
        files: invRes.files,
      ),
      errors: const [],
    );
  }

  /// 安全解压用户编译的 `.zip` 前端包/字体包至目标沙箱目录（校验穿越、二进制、字体白名单与 SHA-256 摘要）
  static Future<({WebBundleManifest? manifest, Directory? rootDir, List<String> errors})>
      extractZipSafely({
    required File zipFile,
    required Directory bundlesRoot,
    bool checkCompatibility = false,
    String? currentPlatform,
    Iterable<String>? availableNamespaces,
  }) async {
    final bytes = await zipFile.readAsBytes();
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (e) {
      return (manifest: null, rootDir: null, errors: ['压缩包解压失败: $e']);
    }

    String? manifestText;
    final fileMap = <String, List<int>>{};
    for (final f in archive.files) {
      if (!f.isFile) continue;
      final err = validateRelativePath(f.name);
      if (err != null) return (manifest: null, rootDir: null, errors: [err]);
      final norm = f.name.replaceAll('\\', '/').trim();
      final data = f.content as List<int>;
      fileMap[norm] = data;
      if (norm == manifestFileName) manifestText = utf8.decode(data);
    }
    if (manifestText == null) {
      return (manifest: null, rootDir: null, errors: ['压缩包根目录缺少 $manifestFileName 清单文件']);
    }
    final parsed = parseAndValidate(
      manifestText,
      checkCompatibility: checkCompatibility,
      currentPlatform: currentPlatform,
      availableNamespaces: availableNamespaces,
    );
    if (parsed.manifest == null) return (manifest: null, rootDir: null, errors: parsed.errors);
    final manifest = parsed.manifest!;

    if (manifest.isFontBundle) {
      for (final entry in fileMap.keys) {
        final fontErr = WebBundleFontManifestHelper.validateFontBundleEntry(entry, manifestFileName);
        if (fontErr != null) return (manifest: null, rootDir: null, errors: [fontErr]);
      }
    }
    if (manifest.files.isNotEmpty) {
      for (final e in manifest.files.entries) {
        final content = fileMap[e.key];
        if (content == null) {
          return (manifest: null, rootDir: null, errors: ['压缩包缺少清单声明文件: ${e.key}']);
        }
        final actual = sha256.convert(content).toString().toLowerCase();
        if (actual != e.value) {
          return (manifest: null, rootDir: null, errors: ['文件 SHA-256 校验失败: ${e.key}']);
        }
      }
    }

    final dest = Directory(p.join(bundlesRoot.path, manifest.id));
    if (await dest.exists()) await dest.delete(recursive: true);
    await dest.create(recursive: true);

    for (final e in fileMap.entries) {
      final out = File(p.join(dest.path, e.key.replaceAll('/', Platform.pathSeparator)));
      await out.parent.create(recursive: true);
      await out.writeAsBytes(e.value, flush: true);
    }
    return (manifest: manifest, rootDir: dest, errors: const <String>[]);
  }
}
