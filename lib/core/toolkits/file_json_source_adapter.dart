import 'dart:convert';
import 'dart:io';
import '../database/app_database.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';

/// 集合型规则私有 JSON 文件的字段映射协议
class FileJsonSourceFieldMapping {
  final String idKey;
  final String nameKey;
  final String urlKey;
  final String groupKey;
  final String enabledKey;
  final String disabledKey;

  const FileJsonSourceFieldMapping({
    this.idKey = '',
    this.nameKey = 'name',
    this.urlKey = 'url',
    this.groupKey = '',
    this.enabledKey = '',
    this.disabledKey = '',
  });

  bool isEnabled(Map<String, dynamic> row) {
    if (disabledKey.isNotEmpty) return row[disabledKey] != true;
    if (enabledKey.isNotEmpty) return row[enabledKey] != false;
    return true;
  }

  Map<String, dynamic> applyEnabled(Map<String, dynamic> row, bool enabled) {
    final copy = Map<String, dynamic>.from(row);
    if (disabledKey.isNotEmpty) {
      copy[disabledKey] = !enabled;
    } else if (enabledKey.isNotEmpty) {
      copy[enabledKey] = enabled;
    }
    return copy;
  }

  String identityOf(Map<String, dynamic> row) {
    if (idKey.isNotEmpty) {
      final idVal = '${row[idKey] ?? ''}'.trim();
      if (idVal.isNotEmpty) return idVal;
    }
    return '${row[nameKey] ?? ''}'.trim();
  }

  String nameOf(Map<String, dynamic> row) => '${row[nameKey] ?? ''}'.trim();

  String urlOf(Map<String, dynamic> row) => urlKey.isNotEmpty ? '${row[urlKey] ?? ''}'.trim() : '';

  String groupOf(Map<String, dynamic> row) => groupKey.isNotEmpty ? '${row[groupKey] ?? ''}'.trim() : '';

  factory FileJsonSourceFieldMapping.fromJson(Map<String, dynamic> json) => FileJsonSourceFieldMapping(
        idKey: '${json['idKey'] ?? ''}'.trim(),
        nameKey: '${json['nameKey'] ?? 'name'}'.trim().isNotEmpty ? '${json['nameKey'] ?? 'name'}'.trim() : 'name',
        urlKey: '${json['urlKey'] ?? 'url'}'.trim(),
        groupKey: '${json['groupKey'] ?? ''}'.trim(),
        enabledKey: '${json['enabledKey'] ?? ''}'.trim(),
        disabledKey: '${json['disabledKey'] ?? ''}'.trim(),
      );
}

/// 写回私有 JSON 后需要同步刷新或清理的 `putVar` 键指令
class FileJsonSourceSyncVar {
  final String op; // putContent | putTimestamp | delete
  final String key;

  const FileJsonSourceSyncVar({required this.op, required this.key});

  String resolveKey({required String title, required String id, required String filePath}) =>
      key.replaceAll('{title}', title).replaceAll('{id}', id).replaceAll('{filePath}', filePath);

  factory FileJsonSourceSyncVar.fromJson(Map<String, dynamic> json) => FileJsonSourceSyncVar(
        op: '${json['op'] ?? 'putContent'}'.trim(),
        key: '${json['key'] ?? ''}'.trim(),
      );
}

/// 声明式集合型文件源适配器配置
class FileJsonSourceAdapterConfig {
  final String id;
  final String filePath;
  final List<String> mirrorPaths;
  final String listPath;
  final FileJsonSourceFieldMapping fields;
  final List<FileJsonSourceSyncVar> syncVars;
  final String subtitle;
  final String description;

  const FileJsonSourceAdapterConfig({
    required this.id,
    required this.filePath,
    this.mirrorPaths = const [],
    this.listPath = '',
    this.fields = const FileJsonSourceFieldMapping(),
    this.syncVars = const [],
    this.subtitle = '集合源',
    this.description = '',
  });

  static bool isSafeHikerPath(String rawPath) {
    final trimmed = rawPath.trim();
    if (!trimmed.startsWith('hiker://files/')) return false;
    final rel = trimmed.substring('hiker://files/'.length);
    if (rel.isEmpty || rel.contains('\x00')) return false;
    final segs = rel.split(RegExp(r'[/\\]'));
    return !segs.any((s) => s == '..');
  }

  bool get isValid =>
      id.trim().isNotEmpty &&
      isSafeHikerPath(filePath) &&
      mirrorPaths.every(isSafeHikerPath);

  static FileJsonSourceAdapterConfig? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final id = '${map['id'] ?? ''}'.trim();
    final filePath = '${map['filePath'] ?? ''}'.trim();
    final mirrors = map['mirrorPaths'] is List
        ? (map['mirrorPaths'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList()
        : const <String>[];
    final fieldsMap = map['fields'] is Map ? Map<String, dynamic>.from(map['fields'] as Map) : const <String, dynamic>{};
    final syncList = map['syncVars'] is List
        ? (map['syncVars'] as List)
            .whereType<Map>()
            .map((m) => FileJsonSourceSyncVar.fromJson(Map<String, dynamic>.from(m)))
            .where((v) => v.key.isNotEmpty)
            .toList()
        : const <FileJsonSourceSyncVar>[];
    final cfg = FileJsonSourceAdapterConfig(
      id: id,
      filePath: filePath,
      mirrorPaths: mirrors,
      listPath: '${map['listPath'] ?? ''}'.trim(),
      fields: FileJsonSourceFieldMapping.fromJson(fieldsMap),
      syncVars: syncList,
      subtitle: '${map['subtitle'] ?? '集合源'}'.trim(),
      description: '${map['description'] ?? ''}'.trim(),
    );
    return cfg.isValid ? cfg : null;
  }
}

/// 单一通用集合型私有 JSON 文件源读写适配器（原地读写、保留未知字段、支持镜像与 syncVars）
class FileJsonSourceStoreAdapter {
  final FileJsonSourceAdapterConfig config;
  final String? ruleFilesDirectoryOverride;
  final String ruleTitle;

  const FileJsonSourceStoreAdapter({
    required this.config,
    this.ruleFilesDirectoryOverride,
    this.ruleTitle = '',
  });

  File? _resolveReadable(String virtualPath) {
    if (!FileJsonSourceAdapterConfig.isSafeHikerPath(virtualPath)) return null;
    return EngineFileSystemBridge.resolveReadableHikerFile(
      virtualPath,
      ruleFilesDirectory: ruleFilesDirectoryOverride,
    );
  }

  File _resolveWritable(String virtualPath) {
    if (!FileJsonSourceAdapterConfig.isSafeHikerPath(virtualPath)) {
      throw ArgumentError.value(virtualPath, 'virtualPath', '仅允许合法的 hiker://files/ 沙箱路径');
    }
    return EngineFileSystemBridge.resolveHikerFile(
          virtualPath,
          ruleFilesDirectory: ruleFilesDirectoryOverride,
        ) ??
        File(
          EngineFileSystemBridge.resolveAbsolutePath(
            virtualPath,
            ruleFilesDirectory: ruleFilesDirectoryOverride,
          ),
        );
  }

  Future<bool> exists() async {
    if (!config.isValid) return false;
    final file = _resolveReadable(config.filePath);
    return file != null && await file.exists();
  }

  Future<({Object? root, List<Map<String, dynamic>> items})> _readDocument() async {
    if (!config.isValid) return (root: null, items: const <Map<String, dynamic>>[]);
    try {
      final file = _resolveReadable(config.filePath);
      if (file == null || !await file.exists()) {
        return (root: null, items: const <Map<String, dynamic>>[]);
      }
      final raw = (await file.readAsString()).trim();
      if (raw.isEmpty) return (root: null, items: const <Map<String, dynamic>>[]);
      final decoded = jsonDecode(raw);
      final target = _extractListNode(decoded, config.listPath);
      if (target is! List) return (root: decoded, items: const <Map<String, dynamic>>[]);
      final items = target
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .where((m) => config.fields.nameOf(m).isNotEmpty)
          .toList(growable: false);
      return (root: decoded, items: items);
    } catch (_) {
      return (root: null, items: const <Map<String, dynamic>>[]);
    }
  }

  Object? _extractListNode(Object? root, String listPath) {
    if (listPath.isEmpty) return root;
    Object? cur = root;
    for (final seg in listPath.split('.')) {
      if (cur is Map && seg.isNotEmpty) {
        cur = cur[seg];
      } else {
        return null;
      }
    }
    return cur;
  }

  Object _replaceListNode(Object? root, String listPath, List<Map<String, dynamic>> nextItems) {
    if (listPath.isEmpty) return nextItems;
    final segs = listPath.split('.').where((s) => s.isNotEmpty).toList();
    final container = root is Map ? Map<String, dynamic>.from(root) : <String, dynamic>{};
    Map<String, dynamic> cursor = container;
    for (var i = 0; i < segs.length - 1; i++) {
      final next = cursor[segs[i]];
      final cloned = next is Map ? Map<String, dynamic>.from(next) : <String, dynamic>{};
      cursor[segs[i]] = cloned;
      cursor = cloned;
    }
    cursor[segs.last] = nextItems;
    return container;
  }

  Future<List<Map<String, dynamic>>> loadItems() async => (await _readDocument()).items;

  Future<void> _saveItems(Object? root, List<Map<String, dynamic>> items) async {
    if (!config.isValid) {
      throw StateError('非法的 sourceStoreAdapter 配置: ${config.id}');
    }
    final payload = jsonEncode(_replaceListNode(root, config.listPath, items));
    final targets = [config.filePath, ...config.mirrorPaths];
    for (final virtualPath in targets) {
      final file = _resolveWritable(virtualPath);
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(payload);
      await tmp.rename(file.path);
    }
    EngineFileSystemBridge.invalidateDirCache();
    await _applySyncVars(payload);
  }

  Future<void> _applySyncVars(String payload) async {
    if (config.syncVars.isEmpty) return;
    if (!AppDatabase.isInitialized || !AppDatabase.instance.isDatabaseOpen) return;
    final ts = DateTime.now().millisecondsSinceEpoch.toString();
    final title = ruleTitle.isNotEmpty ? ruleTitle : config.id;
    for (final sv in config.syncVars) {
      final resolvedKey = sv.resolveKey(title: title, id: config.id, filePath: config.filePath);
      if (resolvedKey.isEmpty) continue;
      if (sv.op == 'putContent') {
        await AppDatabase.instance.putVar(resolvedKey, payload);
      } else if (sv.op == 'putTimestamp') {
        await AppDatabase.instance.putVar(resolvedKey, ts);
      } else if (sv.op == 'delete') {
        await AppDatabase.instance.deleteVar(resolvedKey);
      }
    }
  }

  int _findIndex(List<Map<String, dynamic>> list, String key) {
    final target = key.trim();
    return list.indexWhere((e) => config.fields.identityOf(e) == target || config.fields.nameOf(e) == target);
  }

  Future<void> toggleItem(String key, bool enabled) async {
    final doc = await _readDocument();
    final list = doc.items.map((m) => Map<String, dynamic>.from(m)).toList();
    final idx = _findIndex(list, key);
    if (idx < 0) return;
    list[idx] = config.fields.applyEnabled(list[idx], enabled);
    await _saveItems(doc.root, list);
  }

  Future<void> pinItem(String key) async {
    final doc = await _readDocument();
    final list = doc.items.map((m) => Map<String, dynamic>.from(m)).toList();
    final idx = _findIndex(list, key);
    if (idx < 0) return;
    final picked = config.fields.applyEnabled(list.removeAt(idx), true);
    list.insert(0, picked);
    await _saveItems(doc.root, list);
  }

  Future<void> deleteItem(String key) async {
    final doc = await _readDocument();
    final list = doc.items.map((m) => Map<String, dynamic>.from(m)).toList();
    final idx = _findIndex(list, key);
    if (idx < 0) return;
    list.removeAt(idx);
    await _saveItems(doc.root, list);
  }

  Future<void> batchToggle(bool enableAll) async {
    final doc = await _readDocument();
    if (doc.items.isEmpty) return;
    final list = doc.items.map((m) => config.fields.applyEnabled(m, enableAll)).toList();
    await _saveItems(doc.root, list);
  }

  Future<int> importRawJson(String rawJson) async {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) return 0;
    final parsed = jsonDecode(trimmed);
    final incoming = parsed is List
        ? parsed.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList()
        : (parsed is Map ? [Map<String, dynamic>.from(parsed)] : const <Map<String, dynamic>>[]);
    if (incoming.isEmpty) return 0;

    final doc = await _readDocument();
    final list = doc.items.map((m) => Map<String, dynamic>.from(m)).toList();
    var added = 0;
    for (final row in incoming) {
      final name = config.fields.nameOf(row);
      if (name.isEmpty) continue;
      final id = config.fields.identityOf(row);
      final idx = _findIndex(list, id);
      if (idx >= 0) {
        list[idx] = {...list[idx], ...row};
      } else {
        list.add(row);
        added++;
      }
    }
    await _saveItems(doc.root, list);
    return added;
  }
}
