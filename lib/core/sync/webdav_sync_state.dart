import 'dart:convert';
import '../database/app_database.dart';

/// WebDAV 本地远端同步状态与独立推拉游标持久化辅助器
class WebDavSyncState {
  static const String stateVarKey = 'sys_webdav_sync_state';
  static const String pushCursorKey = 'sys_last_push_timestamp';
  static const String pullCursorKey = 'sys_last_pull_timestamp';
  static const String legacyCursorKey = 'sys_last_sync_timestamp';
  static const int maxAppliedDeltaHistory = 600;

  final bool hasSyncedBefore;
  final String remoteDir;
  final bool hadSnapshotFile;
  final bool hadDeltaFiles;
  final int lastSnapshotAt;
  final int lastFullCompactionAt;
  final int lastAutoPushAt;
  final int lastAutoPullAt;
  final int cloudDeletedDetectedAt;
  final int compactedUntilTs;
  final String lastSnapshotEtag;
  final List<String> appliedDeltaIds;
  final Map<String, String> syncV2Hashes;
  final Map<String, String> syncV2RuleHashes;
  final int lastV2SyncedAt;
  final Map<String, int> lastV2Stats;
  final List<String> snapshotFiles;

  const WebDavSyncState({
    this.hasSyncedBefore = false,
    this.remoteDir = '/deepcloud',
    this.hadSnapshotFile = false,
    this.hadDeltaFiles = false,
    this.lastSnapshotAt = 0,
    this.lastFullCompactionAt = 0,
    this.lastAutoPushAt = 0,
    this.lastAutoPullAt = 0,
    this.cloudDeletedDetectedAt = 0,
    this.compactedUntilTs = 0,
    this.lastSnapshotEtag = '',
    this.appliedDeltaIds = const [],
    this.syncV2Hashes = const {},
    this.syncV2RuleHashes = const {},
    this.lastV2SyncedAt = 0,
    this.lastV2Stats = const {},
    this.snapshotFiles = const [],
  });

  bool get isCloudDeleted => cloudDeletedDetectedAt > 0;

  static String normalizeRemoteDir(String raw) {
    var s = raw.trim().replaceAll('\\', '/');
    if (s.isEmpty || s == '/hiker' || s == 'hiker') return '/deepcloud';
    if (!s.startsWith('/')) s = '/$s';
    while (s.length > 1 && s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  Map<String, dynamic> toMap() => {
        'hasSyncedBefore': hasSyncedBefore,
        'remoteDir': remoteDir,
        'hadSnapshotFile': hadSnapshotFile,
        'hadDeltaFiles': hadDeltaFiles,
        'lastSnapshotAt': lastSnapshotAt,
        'lastFullCompactionAt': lastFullCompactionAt,
        'lastAutoPushAt': lastAutoPushAt,
        'lastAutoPullAt': lastAutoPullAt,
        'cloudDeletedDetectedAt': cloudDeletedDetectedAt,
        'compactedUntilTs': compactedUntilTs,
        'lastSnapshotEtag': lastSnapshotEtag,
        'appliedDeltaIds': appliedDeltaIds,
        'syncV2Hashes': syncV2Hashes,
        'syncV2RuleHashes': syncV2RuleHashes,
        'lastV2SyncedAt': lastV2SyncedAt,
        'lastV2Stats': lastV2Stats,
        'snapshotFiles': snapshotFiles,
      };

  static Map<String, String> _toStringMap(dynamic raw) {
    if (raw is! Map) return const {};
    return {for (final e in raw.entries) '${e.key}': '${e.value}'};
  }

  static Map<String, int> _toIntMap(dynamic raw) {
    if (raw is! Map) return const {};
    final out = <String, int>{};
    raw.forEach((k, v) {
      if (v is num) out['$k'] = v.toInt();
    });
    return out;
  }

  factory WebDavSyncState.fromMap(Map<String, dynamic> map) {
    final rawIds = map['appliedDeltaIds'];
    final ids = rawIds is List
        ? rawIds.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    final rawSnaps = map['snapshotFiles'];
    final snaps = rawSnaps is List
        ? rawSnaps.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    return WebDavSyncState(
      hasSyncedBefore: map['hasSyncedBefore'] == true,
      remoteDir: normalizeRemoteDir(map['remoteDir']?.toString() ?? '/deepcloud'),
      hadSnapshotFile: map['hadSnapshotFile'] == true,
      hadDeltaFiles: map['hadDeltaFiles'] == true,
      lastSnapshotAt: (map['lastSnapshotAt'] as num?)?.toInt() ?? 0,
      lastFullCompactionAt: (map['lastFullCompactionAt'] as num?)?.toInt() ?? 0,
      lastAutoPushAt: (map['lastAutoPushAt'] as num?)?.toInt() ?? 0,
      lastAutoPullAt: (map['lastAutoPullAt'] as num?)?.toInt() ?? 0,
      cloudDeletedDetectedAt: (map['cloudDeletedDetectedAt'] as num?)?.toInt() ?? 0,
      compactedUntilTs: (map['compactedUntilTs'] as num?)?.toInt() ?? 0,
      lastSnapshotEtag: map['lastSnapshotEtag']?.toString() ?? '',
      appliedDeltaIds: ids,
      syncV2Hashes: _toStringMap(map['syncV2Hashes']),
      syncV2RuleHashes: _toStringMap(map['syncV2RuleHashes']),
      lastV2SyncedAt: (map['lastV2SyncedAt'] as num?)?.toInt() ?? 0,
      lastV2Stats: _toIntMap(map['lastV2Stats']),
      snapshotFiles: snaps,
    );
  }

  WebDavSyncState copyWith({
    bool? hasSyncedBefore,
    String? remoteDir,
    bool? hadSnapshotFile,
    bool? hadDeltaFiles,
    int? lastSnapshotAt,
    int? lastFullCompactionAt,
    int? lastAutoPushAt,
    int? lastAutoPullAt,
    int? cloudDeletedDetectedAt,
    int? compactedUntilTs,
    String? lastSnapshotEtag,
    List<String>? appliedDeltaIds,
    Map<String, String>? syncV2Hashes,
    Map<String, String>? syncV2RuleHashes,
    int? lastV2SyncedAt,
    Map<String, int>? lastV2Stats,
    List<String>? snapshotFiles,
  }) =>
      WebDavSyncState(
        hasSyncedBefore: hasSyncedBefore ?? this.hasSyncedBefore,
        remoteDir: remoteDir ?? this.remoteDir,
        hadSnapshotFile: hadSnapshotFile ?? this.hadSnapshotFile,
        hadDeltaFiles: hadDeltaFiles ?? this.hadDeltaFiles,
        lastSnapshotAt: lastSnapshotAt ?? this.lastSnapshotAt,
        lastFullCompactionAt: lastFullCompactionAt ?? this.lastFullCompactionAt,
        lastAutoPushAt: lastAutoPushAt ?? this.lastAutoPushAt,
        lastAutoPullAt: lastAutoPullAt ?? this.lastAutoPullAt,
        cloudDeletedDetectedAt: cloudDeletedDetectedAt ?? this.cloudDeletedDetectedAt,
        compactedUntilTs: compactedUntilTs ?? this.compactedUntilTs,
        lastSnapshotEtag: lastSnapshotEtag ?? this.lastSnapshotEtag,
        appliedDeltaIds: appliedDeltaIds ?? this.appliedDeltaIds,
        syncV2Hashes: syncV2Hashes ?? this.syncV2Hashes,
        syncV2RuleHashes: syncV2RuleHashes ?? this.syncV2RuleHashes,
        lastV2SyncedAt: lastV2SyncedAt ?? this.lastV2SyncedAt,
        lastV2Stats: lastV2Stats ?? this.lastV2Stats,
        snapshotFiles: snapshotFiles ?? this.snapshotFiles,
      );

  static Future<WebDavSyncState> load() async {
    try {
      final raw = await AppDatabase.instance.getVar(stateVarKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return WebDavSyncState.fromMap(Map<String, dynamic>.from(decoded));
        }
      }
    } catch (_) {}
    final legacyTs = await getLegacyCursor();
    if (legacyTs > 0) {
      return const WebDavSyncState(hasSyncedBefore: true);
    }
    return const WebDavSyncState();
  }

  static Future<void> save(WebDavSyncState state) async {
    await AppDatabase.instance.runWithoutChangeNotification(
      () => AppDatabase.instance.putVar(stateVarKey, jsonEncode(state.toMap())),
    );
  }

  static Future<int> getLegacyCursor() async =>
      int.tryParse(await AppDatabase.instance.getVar(legacyCursorKey) ?? '0') ?? 0;

  static Future<int> getPushCursor() async {
    final pushTs = int.tryParse(await AppDatabase.instance.getVar(pushCursorKey) ?? '0') ?? 0;
    if (pushTs > 0) return pushTs;
    return getLegacyCursor();
  }

  static Future<int> getPullCursor() async {
    final pullTs = int.tryParse(await AppDatabase.instance.getVar(pullCursorKey) ?? '0') ?? 0;
    if (pullTs > 0) return pullTs;
    return getLegacyCursor();
  }

  static Future<void> savePushCursor(int ts) async {
    if (ts <= 0) return;
    await AppDatabase.instance.runWithoutChangeNotification(() async {
      final cur = await getPushCursor();
      if (ts > cur) {
        await AppDatabase.instance.putVar(pushCursorKey, ts.toString());
        await AppDatabase.instance.putVar(legacyCursorKey, ts.toString());
      }
    });
  }

  static Future<void> savePullCursor(int ts) async {
    if (ts <= 0) return;
    await AppDatabase.instance.runWithoutChangeNotification(() async {
      final cur = await getPullCursor();
      if (ts > cur) {
        await AppDatabase.instance.putVar(pullCursorKey, ts.toString());
        await AppDatabase.instance.putVar(legacyCursorKey, ts.toString());
      }
    });
  }

  static Future<void> resetAllCursorsAndState({String remoteDir = '/deepcloud'}) async {
    await AppDatabase.instance.runWithoutChangeNotification(() async {
      await AppDatabase.instance.putVar(pushCursorKey, '0');
      await AppDatabase.instance.putVar(pullCursorKey, '0');
      await AppDatabase.instance.putVar(legacyCursorKey, '0');
      await AppDatabase.instance.putVar(
        stateVarKey,
        jsonEncode(WebDavSyncState(remoteDir: normalizeRemoteDir(remoteDir)).toMap()),
      );
    });
  }

  static List<String> appendAppliedDeltaIds(List<String> existing, Iterable<String> added) {
    final seen = <String>{...existing};
    final result = <String>[...existing];
    for (final id in added) {
      if (id.isNotEmpty && seen.add(id)) {
        result.add(id);
      }
    }
    if (result.length > maxAppliedDeltaHistory) {
      return result.sublist(result.length - maxAppliedDeltaHistory);
    }
    return result;
  }
}
