/// 同步配置与快照模型 (对齐 PC 端 HikerWebDavSyncManager 与 hikerSyncStore 契约)
class WebDavConfig {
  final String url;
  final String username;
  final String password;
  final String remoteDir;
  final bool autoSyncOnStartup;
  final bool autoPushEnabled;
  final bool wifiOnly;
  final int syncIntervalMinutes;
  final int snapshotIntervalHours;
  final bool allowSelfSignedCert;

  const WebDavConfig({
    this.url = '',
    this.username = '',
    this.password = '',
    this.remoteDir = '/deepcloud',
    this.autoSyncOnStartup = false,
    this.autoPushEnabled = true,
    this.wifiOnly = true,
    this.syncIntervalMinutes = 15,
    this.snapshotIntervalHours = 24,
    this.allowSelfSignedCert = false,
  });

  Map<String, dynamic> toMap() => {
        'url': url,
        'username': username,
        'password': password,
        'remoteDir': remoteDir,
        'autoSyncOnStartup': autoSyncOnStartup,
        'autoPushEnabled': autoPushEnabled,
        'wifiOnly': wifiOnly,
        'syncIntervalMinutes': syncIntervalMinutes,
        'snapshotIntervalHours': snapshotIntervalHours,
        'allowSelfSignedCert': allowSelfSignedCert,
      };

  factory WebDavConfig.fromMap(Map<String, dynamic> map) {
    final rawSyncMin = map['syncIntervalMinutes'];
    final syncMin = rawSyncMin is num
        ? rawSyncMin.toInt().clamp(0, 1440)
        : (int.tryParse(rawSyncMin?.toString() ?? '') ?? 15).clamp(0, 1440);
    final rawSnapHours = map['snapshotIntervalHours'];
    final snapHours = rawSnapHours is num
        ? rawSnapHours.toInt().clamp(0, 720)
        : (int.tryParse(rawSnapHours?.toString() ?? '') ?? 24).clamp(0, 720);
    return WebDavConfig(
      url: map['url']?.toString() ?? '',
      username: map['username']?.toString() ?? '',
      password: map['password']?.toString() ?? '',
      remoteDir: (map['remoteDir'] == null || map['remoteDir'] == '/hiker')
          ? '/deepcloud'
          : map['remoteDir'].toString(),
      autoSyncOnStartup: map['autoSyncOnStartup'] == true,
      autoPushEnabled: map['autoPushEnabled'] is bool ? map['autoPushEnabled'] as bool : true,
      wifiOnly: map['wifiOnly'] is bool ? map['wifiOnly'] as bool : true,
      syncIntervalMinutes: syncMin,
      snapshotIntervalHours: snapHours,
      allowSelfSignedCert: map['allowSelfSignedCert'] == true,
    );
  }

  WebDavConfig copyWith({
    String? url,
    String? username,
    String? password,
    String? remoteDir,
    bool? autoSyncOnStartup,
    bool? autoPushEnabled,
    bool? wifiOnly,
    int? syncIntervalMinutes,
    int? snapshotIntervalHours,
    bool? allowSelfSignedCert,
  }) =>
      WebDavConfig(
        url: url ?? this.url,
        username: username ?? this.username,
        password: password ?? this.password,
        remoteDir: remoteDir ?? this.remoteDir,
        autoSyncOnStartup: autoSyncOnStartup ?? this.autoSyncOnStartup,
        autoPushEnabled: autoPushEnabled ?? this.autoPushEnabled,
        wifiOnly: wifiOnly ?? this.wifiOnly,
        syncIntervalMinutes: syncIntervalMinutes ?? this.syncIntervalMinutes,
        snapshotIntervalHours: snapshotIntervalHours ?? this.snapshotIntervalHours,
        allowSelfSignedCert: allowSelfSignedCert ?? this.allowSelfSignedCert,
      );
}

/// 同步执行结果报告
class SyncResult {
  final bool success;
  final String message;
  final int ruleCount;
  final int ruleSourceCount;
  final int historyCount;
  final int favoriteCount;
  final bool cloudDeleted;
  final bool skipped;
  final int bytesTransferred;
  final DateTime syncTime;

  SyncResult({
    required this.success,
    required this.message,
    this.ruleCount = 0,
    this.ruleSourceCount = 0,
    this.historyCount = 0,
    this.favoriteCount = 0,
    this.cloudDeleted = false,
    this.skipped = false,
    this.bytesTransferred = 0,
    DateTime? syncTime,
  }) : syncTime = syncTime ?? DateTime.now();
}

/// WebDAV 连通性测试详细报告
class WebDavConnectionResult {
  final bool success;
  final String message;
  final int? statusCode;
  final int? latencyMs;
  final bool dirExists;

  const WebDavConnectionResult({
    required this.success,
    required this.message,
    this.statusCode,
    this.latencyMs,
    this.dirExists = false,
  });
}

/// 墓碑删除记录模型 (Tombstone Record)
class TombstoneRecord {
  final String id;
  final String tableName;
  final String entityId;
  final String entityTitle;
  final int deletedAt;
  final String deviceId;

  const TombstoneRecord({
    required this.id,
    required this.tableName,
    required this.entityId,
    this.entityTitle = '',
    required this.deletedAt,
    this.deviceId = '',
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'table_name': tableName,
        'entity_id': entityId,
        'entity_title': entityTitle,
        'deleted_at': deletedAt,
        'device_id': deviceId,
      };

  factory TombstoneRecord.fromMap(Map<String, dynamic> map) => TombstoneRecord(
        id: map['id']?.toString() ?? '',
        tableName: map['table_name']?.toString() ?? '',
        entityId: map['entity_id']?.toString() ?? '',
        entityTitle: map['entity_title']?.toString() ?? '',
        deletedAt: (map['deleted_at'] as num?)?.toInt() ?? 0,
        deviceId: map['device_id']?.toString() ?? '',
      );
}

/// 实体增量变化集 (包含 upserts 与 deletes)
class DeltaEntityGroup {
  final List<Map<String, dynamic>> upserts;
  final List<Map<String, dynamic>> deletes; // 包含 id, title, deleted_at

  const DeltaEntityGroup({
    this.upserts = const [],
    this.deletes = const [],
  });

  bool get isEmpty => upserts.isEmpty && deletes.isEmpty;
  bool get isNotEmpty => !isEmpty;

  Map<String, dynamic> toMap() => {
        'upserts': upserts,
        'deletes': deletes,
      };

  factory DeltaEntityGroup.fromMap(Map<String, dynamic>? map) {
    if (map == null) return const DeltaEntityGroup();
    final upsertsList = (map['upserts'] as List?)
            ?.map((e) => Map<String, dynamic>.from(e as Map))
            .toList() ??
        const [];
    final deletesList = (map['deletes'] as List?)
            ?.map((e) => Map<String, dynamic>.from(e as Map))
            .toList() ??
        const [];
    return DeltaEntityGroup(upserts: upsertsList, deletes: deletesList);
  }
}

/// 多端增量变更包 (DeltaChangeSet)
class DeltaChangeSet {
  final int schemaVersion;
  final String deviceId;
  final String clientType;
  final int sinceTimestamp;
  final int timestamp;
  final DeltaEntityGroup rules;
  final DeltaEntityGroup ruleSources;
  final DeltaEntityGroup history;
  final DeltaEntityGroup favorites;
  final DeltaEntityGroup storage;

  const DeltaChangeSet({
    this.schemaVersion = 2,
    required this.deviceId,
    this.clientType = 'mobile',
    required this.sinceTimestamp,
    required this.timestamp,
    this.rules = const DeltaEntityGroup(),
    this.ruleSources = const DeltaEntityGroup(),
    this.history = const DeltaEntityGroup(),
    this.favorites = const DeltaEntityGroup(),
    this.storage = const DeltaEntityGroup(),
  });

  bool get isEmpty =>
      rules.isEmpty &&
      ruleSources.isEmpty &&
      history.isEmpty &&
      favorites.isEmpty &&
      storage.isEmpty;
  bool get isNotEmpty => !isEmpty;

  Map<String, dynamic> toMap() => {
        'schema_version': schemaVersion,
        'device_id': deviceId,
        'client_type': clientType,
        'since_timestamp': sinceTimestamp,
        'timestamp': timestamp,
        'changes': {
          'rules': rules.toMap(),
          'rule_sources': ruleSources.toMap(),
          'history': history.toMap(),
          'favorites': favorites.toMap(),
          'storage': storage.toMap(),
        },
      };

  factory DeltaChangeSet.fromMap(Map<String, dynamic> map) {
    final changes = map['changes'] as Map<String, dynamic>? ?? {};
    return DeltaChangeSet(
      schemaVersion: (map['schema_version'] as num?)?.toInt() ?? 2,
      deviceId: map['device_id']?.toString() ?? '',
      clientType: map['client_type']?.toString() ?? 'mobile',
      sinceTimestamp: (map['since_timestamp'] as num?)?.toInt() ?? 0,
      timestamp: (map['timestamp'] as num?)?.toInt() ?? 0,
      rules: DeltaEntityGroup.fromMap(changes['rules'] as Map<String, dynamic>?),
      ruleSources: DeltaEntityGroup.fromMap(changes['rule_sources'] as Map<String, dynamic>?),
      history: DeltaEntityGroup.fromMap(changes['history'] as Map<String, dynamic>?),
      favorites: DeltaEntityGroup.fromMap(changes['favorites'] as Map<String, dynamic>?),
      storage: DeltaEntityGroup.fromMap(changes['storage'] as Map<String, dynamic>?),
    );
  }
}

