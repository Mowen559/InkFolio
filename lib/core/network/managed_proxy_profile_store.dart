import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'managed_proxy_system_helper.dart';

/// 受管代理订阅大文件（按 `providerId` 命名空间隔离，突破 64KB KV 上限，单份支持至 8MB）与运行态持久化存储
class ManagedProxyProfileStore {
  static const int maxProfileBytes = 8 * 1024 * 1024;
  static const int maxProfiles = 24;

  final Directory Function() rootDirProvider;

  const ManagedProxyProfileStore({required this.rootDirProvider});

  Directory get _legacyProfilesDir => Directory(p.join(rootDirProvider().path, 'profiles'));
  File get _snapshotFile => File(p.join(rootDirProvider().path, 'system_proxy_snapshot.json'));
  File get _runtimeStateFile => File(p.join(rootDirProvider().path, 'runtime_state.json'));

  static String sanitizeId(String raw, {String fallbackPrefix = 'item'}) {
    final clean = raw.trim().replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    if (clean.isEmpty || clean == '.' || clean == '..') {
      return '${fallbackPrefix}_${DateTime.now().millisecondsSinceEpoch}';
    }
    return clean.length > 64 ? clean.substring(0, 64) : clean;
  }

  Directory _dirForProvider(String? providerId) {
    final pid = (providerId ?? '').trim();
    if (pid.isEmpty) return _legacyProfilesDir;
    return Directory(p.join(_legacyProfilesDir.path, 'ns_${sanitizeId(pid, fallbackPrefix: 'provider')}'));
  }

  File _indexFileFor(Directory dir) => File(p.join(dir.path, 'profiles_index.json'));
  File _profileFileFor(Directory dir, String safeId) => File(p.join(dir.path, '$safeId.yaml'));

  Future<List<Map<String, dynamic>>> _readIndex(File indexFile) async {
    try {
      if (!await indexFile.exists()) return const [];
      final decoded = jsonDecode(await indexFile.readAsString());
      if (decoded is! List) return const [];
      return decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<Map<String, dynamic>>> listProfiles({String? providerId}) async {
    final dir = _dirForProvider(providerId);
    final items = await _readIndex(_indexFileFor(dir));
    if (items.isNotEmpty || (providerId ?? '').trim().isEmpty) return items;
    // 无痕兼容旧版扁平 profiles/ 目录
    return _readIndex(_indexFileFor(_legacyProfilesDir));
  }

  Future<void> _writeIndex(Directory dir, List<Map<String, dynamic>> items) async {
    await dir.create(recursive: true);
    await _indexFileFor(dir).writeAsString(jsonEncode(items), flush: true);
  }

  Future<Map<String, dynamic>> saveProfile({
    String? providerId,
    String? id,
    required String name,
    String url = '',
    required String raw,
    String format = 'clash_yaml',
    int nodeCount = 0,
    Map<String, dynamic> byType = const {},
    String primaryGroup = '',
  }) async {
    final rawBytes = utf8.encode(raw);
    if (rawBytes.isEmpty) return {'ok': false, 'message': '订阅内容为空'};
    if (rawBytes.length > maxProfileBytes) return {'ok': false, 'message': '订阅文件超过 8MB 上限'};

    final dir = _dirForProvider(providerId);
    final safeId = sanitizeId(id ?? '', fallbackPrefix: 'sub');
    await dir.create(recursive: true);
    await _profileFileFor(dir, safeId).writeAsBytes(rawBytes, flush: true);

    final existing = await _readIndex(_indexFileFor(dir));
    final meta = <String, dynamic>{
      'id': safeId,
      'name': name.trim().isEmpty ? safeId : name.trim(),
      'url': url.trim(),
      'format': format.trim().isEmpty ? 'clash_yaml' : format.trim(),
      'nodeCount': nodeCount,
      'byType': byType,
      'primaryGroup': primaryGroup.trim(),
      'sizeBytes': rawBytes.length,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    };
    final next = <Map<String, dynamic>>[
      meta,
      ...existing.where((item) => '${item['id'] ?? ''}' != safeId),
    ];
    if (next.length > maxProfiles) {
      for (final evicted in next.sublist(maxProfiles)) {
        final f = _profileFileFor(dir, sanitizeId('${evicted['id'] ?? ''}', fallbackPrefix: 'sub'));
        if (await f.exists()) await f.delete().catchError((_) => f);
      }
      next.removeRange(maxProfiles, next.length);
    }
    await _writeIndex(dir, next);
    return {'ok': true, 'data': meta};
  }

  Future<Map<String, dynamic>> loadProfile(String id, {String? providerId}) async {
    final safeId = sanitizeId(id, fallbackPrefix: 'sub');
    var dir = _dirForProvider(providerId);
    var file = _profileFileFor(dir, safeId);
    if (!await file.exists() && (providerId ?? '').trim().isNotEmpty) {
      dir = _legacyProfilesDir;
      file = _profileFileFor(dir, safeId);
    }
    if (!await file.exists()) return {'ok': false, 'message': '订阅文件不存在: $safeId'};
    final raw = await file.readAsString();
    final items = await _readIndex(_indexFileFor(dir));
    final meta = items.firstWhere((e) => '${e['id'] ?? ''}' == safeId, orElse: () => {'id': safeId, 'name': safeId});
    return {'ok': true, 'data': {...meta, 'raw': raw}};
  }

  Future<Map<String, dynamic>> deleteProfile(String id, {String? providerId}) async {
    final safeId = sanitizeId(id, fallbackPrefix: 'sub');
    final dir = _dirForProvider(providerId);
    final file = _profileFileFor(dir, safeId);
    if (await file.exists()) await file.delete().catchError((_) => file);
    final existing = await _readIndex(_indexFileFor(dir));
    final next = existing.where((e) => '${e['id'] ?? ''}' != safeId).toList();
    await _writeIndex(dir, next);
    return {'ok': true, 'data': next};
  }

  Future<void> cleanupProvider(String providerId) async {
    if (providerId.trim().isEmpty) return;
    final dir = _dirForProvider(providerId);
    if (await dir.exists()) await dir.delete(recursive: true).catchError((_) => dir);
  }

  Future<void> saveRuntimeState(Map<String, dynamic> state) async {
    try {
      await rootDirProvider().create(recursive: true);
      await _runtimeStateFile.writeAsString(jsonEncode(state), flush: true);
    } catch (_) {}
  }

  Future<Map<String, dynamic>> readRuntimeState() async {
    try {
      if (!await _runtimeStateFile.exists()) return const {};
      final decoded = jsonDecode(await _runtimeStateFile.readAsString());
      return decoded is Map ? Map<String, dynamic>.from(decoded) : const {};
    } catch (_) {
      return const {};
    }
  }

  Future<void> persistSystemProxySnapshot(SystemProxySnapshot snapshot, {required int managedPort}) async {
    try {
      await rootDirProvider().create(recursive: true);
      await _snapshotFile.writeAsString(jsonEncode({...snapshot.toJson(), 'managedPort': managedPort}), flush: true);
    } catch (_) {}
  }

  Future<({SystemProxySnapshot snapshot, int managedPort})?> readSystemProxySnapshot() async {
    try {
      if (!await _snapshotFile.exists()) return null;
      final decoded = jsonDecode(await _snapshotFile.readAsString());
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      return (snapshot: SystemProxySnapshot.fromJson(map), managedPort: int.tryParse('${map['managedPort'] ?? 0}') ?? 0);
    } catch (_) {
      return null;
    }
  }

  Future<void> clearSystemProxySnapshot() async {
    try {
      if (await _snapshotFile.exists()) await _snapshotFile.delete();
    } catch (_) {}
  }
}
