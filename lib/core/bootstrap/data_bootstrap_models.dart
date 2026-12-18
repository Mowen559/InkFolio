import 'dart:convert';

enum BootstrapDomain {
  runtimeEnv('runtime_env', '运行环境与依赖', 1),
  tvbox('tvbox', 'TVBox 订阅源', 2),
  catvod('catvod', 'CatVod 猫源订阅', 3),
  hiker('hiker', '海阔视界短口令', 4),
  python('python', 'Python 爬虫文件', 5);

  final String wireName;
  final String label;
  final int priorityOrder;

  const BootstrapDomain(this.wireName, this.label, this.priorityOrder);

  static BootstrapDomain parse(dynamic raw) {
    final v = '${raw ?? ''}'.trim().toLowerCase();
    for (final d in BootstrapDomain.values) {
      if (d.wireName == v || d.name.toLowerCase() == v) return d;
    }
    return BootstrapDomain.tvbox;
  }
}

enum BootstrapTaskStatus {
  pending('pending', '等待中'),
  downloading('downloading', '下载中'),
  installing('installing', '配置中'),
  completed('completed', '已完成'),
  failed('failed', '失败'),
  paused('paused', '已暂停');

  final String wireName;
  final String label;

  const BootstrapTaskStatus(this.wireName, this.label);

  static BootstrapTaskStatus parse(dynamic raw) {
    final v = '${raw ?? ''}'.trim().toLowerCase();
    for (final s in BootstrapTaskStatus.values) {
      if (s.wireName == v) return s;
    }
    return BootstrapTaskStatus.pending;
  }

  bool get isResumable =>
      this == pending || this == downloading || this == installing || this == failed || this == paused;
}

class BootstrapSectionMeta {
  final BootstrapDomain domain;
  final String title;
  final String subtitle;
  final String manifestPath;
  final int order;
  final bool recommended;

  const BootstrapSectionMeta({
    required this.domain,
    required this.title,
    this.subtitle = '',
    required this.manifestPath,
    this.order = 0,
    this.recommended = false,
  });

  factory BootstrapSectionMeta.fromJson(Map<String, dynamic> json) => BootstrapSectionMeta(
        domain: BootstrapDomain.parse(json['id'] ?? json['domain']),
        title: '${json['title'] ?? ''}'.trim(),
        subtitle: '${json['subtitle'] ?? ''}'.trim(),
        manifestPath: '${json['manifestPath'] ?? ''}'.trim(),
        order: (json['order'] as num?)?.toInt() ?? 0,
        recommended: json['recommended'] == true,
      );
}

class BootstrapCatalogItem {
  final String id;
  final BootstrapDomain domain;
  final String title;
  final String description;
  final bool recommended;
  final List<String> tags;
  final List<String> platforms;
  final String url;
  final List<String> backupUrls;
  final String command;
  final String targetGroup;
  final String scriptPath;
  final String sha256;
  final int sizeBytes;
  final String runtimeId;
  final String runtimeKind;
  final String indexUrl;
  final List<String> packages;

  const BootstrapCatalogItem({
    required this.id,
    required this.domain,
    required this.title,
    this.description = '',
    this.recommended = false,
    this.tags = const [],
    this.platforms = const [],
    this.url = '',
    this.backupUrls = const [],
    this.command = '',
    this.targetGroup = '',
    this.scriptPath = '',
    this.sha256 = '',
    this.sizeBytes = 0,
    this.runtimeId = '',
    this.runtimeKind = '',
    this.indexUrl = '',
    this.packages = const [],
  });

  bool matchesPlatform(String platformTag) =>
      platforms.isEmpty || platforms.any((p) => p.toLowerCase() == platformTag.toLowerCase());

  factory BootstrapCatalogItem.fromJson(BootstrapDomain domain, Map<String, dynamic> json) =>
      BootstrapCatalogItem(
        id: '${json['id'] ?? ''}'.trim(),
        domain: domain,
        title: '${json['title'] ?? json['id'] ?? ''}'.trim(),
        description: '${json['description'] ?? ''}'.trim(),
        recommended: json['recommended'] == true,
        tags: (json['tags'] is List) ? (json['tags'] as List).map((e) => '$e'.trim()).toList() : const [],
        platforms:
            (json['platforms'] is List) ? (json['platforms'] as List).map((e) => '$e'.trim()).toList() : const [],
        url: '${json['url'] ?? ''}'.trim(),
        backupUrls:
            (json['backupUrls'] is List) ? (json['backupUrls'] as List).map((e) => '$e'.trim()).toList() : const [],
        command: '${json['command'] ?? ''}'.trim(),
        targetGroup: '${json['targetGroup'] ?? ''}'.trim(),
        scriptPath: '${json['scriptPath'] ?? ''}'.trim(),
        sha256: '${json['sha256'] ?? ''}'.trim(),
        sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
        runtimeId: '${json['runtimeId'] ?? ''}'.trim(),
        runtimeKind: '${json['kind'] ?? ''}'.trim(),
        indexUrl: '${json['indexUrl'] ?? ''}'.trim(),
        packages:
            (json['packages'] is List) ? (json['packages'] as List).map((e) => '$e'.trim()).toList() : const [],
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'domain': domain.wireName,
        'title': title,
        'description': description,
        'recommended': recommended,
        'tags': tags,
        'platforms': platforms,
        'url': url,
        'backupUrls': backupUrls,
        'command': command,
        'targetGroup': targetGroup,
        'scriptPath': scriptPath,
        'sha256': sha256,
        'sizeBytes': sizeBytes,
        'runtimeId': runtimeId,
        'kind': runtimeKind,
        'indexUrl': indexUrl,
        'packages': packages,
      };
}

class BootstrapArtifact {
  final BootstrapDomain domain;
  final String packId;
  final String ruleId;
  final String ruleTitle;
  final String filePath;
  final String sourceId;
  final String runtimeId;
  final String runtimeKind;

  const BootstrapArtifact({
    required this.domain,
    this.packId = '',
    this.ruleId = '',
    this.ruleTitle = '',
    this.filePath = '',
    this.sourceId = '',
    this.runtimeId = '',
    this.runtimeKind = '',
  });

  factory BootstrapArtifact.fromJson(Map<String, dynamic> json) => BootstrapArtifact(
        domain: BootstrapDomain.parse(json['domain']),
        packId: '${json['packId'] ?? ''}',
        ruleId: '${json['ruleId'] ?? ''}',
        ruleTitle: '${json['ruleTitle'] ?? ''}',
        filePath: '${json['filePath'] ?? ''}',
        sourceId: '${json['sourceId'] ?? ''}',
        runtimeId: '${json['runtimeId'] ?? ''}',
        runtimeKind: '${json['runtimeKind'] ?? ''}',
      );

  Map<String, dynamic> toJson() => {
        'domain': domain.wireName,
        if (packId.isNotEmpty) 'packId': packId,
        if (ruleId.isNotEmpty) 'ruleId': ruleId,
        if (ruleTitle.isNotEmpty) 'ruleTitle': ruleTitle,
        if (filePath.isNotEmpty) 'filePath': filePath,
        if (sourceId.isNotEmpty) 'sourceId': sourceId,
        if (runtimeId.isNotEmpty) 'runtimeId': runtimeId,
        if (runtimeKind.isNotEmpty) 'runtimeKind': runtimeKind,
      };
}

class BootstrapItemCheckpoint {
  final BootstrapCatalogItem item;
  final BootstrapTaskStatus status;
  final int progressBytes;
  final int totalBytes;
  final String tempFilePath;
  final int retryCount;
  final String errorMessage;
  final BootstrapArtifact? artifact;
  final int updatedAtMs;

  const BootstrapItemCheckpoint({
    required this.item,
    this.status = BootstrapTaskStatus.pending,
    this.progressBytes = 0,
    this.totalBytes = 0,
    this.tempFilePath = '',
    this.retryCount = 0,
    this.errorMessage = '',
    this.artifact,
    this.updatedAtMs = 0,
  });

  String get itemId => item.id;
  BootstrapDomain get domain => item.domain;

  BootstrapItemCheckpoint copyWith({
    BootstrapCatalogItem? item,
    BootstrapTaskStatus? status,
    int? progressBytes,
    int? totalBytes,
    String? tempFilePath,
    int? retryCount,
    String? errorMessage,
    BootstrapArtifact? artifact,
    bool clearArtifact = false,
    int? updatedAtMs,
  }) =>
      BootstrapItemCheckpoint(
        item: item ?? this.item,
        status: status ?? this.status,
        progressBytes: progressBytes ?? this.progressBytes,
        totalBytes: totalBytes ?? this.totalBytes,
        tempFilePath: tempFilePath ?? this.tempFilePath,
        retryCount: retryCount ?? this.retryCount,
        errorMessage: errorMessage ?? this.errorMessage,
        artifact: clearArtifact ? null : (artifact ?? this.artifact),
        updatedAtMs: updatedAtMs ?? DateTime.now().millisecondsSinceEpoch,
      );

  factory BootstrapItemCheckpoint.fromJson(Map<String, dynamic> json) {
    final domain = BootstrapDomain.parse(json['domain'] ?? (json['item'] as Map?)?['domain']);
    final itemMap = json['item'] is Map ? Map<String, dynamic>.from(json['item'] as Map) : const <String, dynamic>{};
    return BootstrapItemCheckpoint(
      item: BootstrapCatalogItem.fromJson(domain, itemMap),
      status: BootstrapTaskStatus.parse(json['status']),
      progressBytes: (json['progressBytes'] as num?)?.toInt() ?? 0,
      totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
      tempFilePath: '${json['tempFilePath'] ?? ''}',
      retryCount: (json['retryCount'] as num?)?.toInt() ?? 0,
      errorMessage: '${json['errorMessage'] ?? ''}',
      artifact: json['artifact'] is Map
          ? BootstrapArtifact.fromJson(Map<String, dynamic>.from(json['artifact'] as Map))
          : null,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'domain': domain.wireName,
        'item': item.toJson(),
        'status': status.wireName,
        'progressBytes': progressBytes,
        'totalBytes': totalBytes,
        'tempFilePath': tempFilePath,
        'retryCount': retryCount,
        'errorMessage': errorMessage,
        if (artifact != null) 'artifact': artifact!.toJson(),
        'updatedAtMs': updatedAtMs,
      };
}

class BootstrapCatalogBundle {
  final String repoUrl;
  final String bootstrapRootUrl;
  final String title;
  final String updatedAt;
  final List<BootstrapSectionMeta> sections;
  final Map<BootstrapDomain, List<BootstrapCatalogItem>> itemsByDomain;

  const BootstrapCatalogBundle({
    required this.repoUrl,
    required this.bootstrapRootUrl,
    required this.title,
    this.updatedAt = '',
    this.sections = const [],
    this.itemsByDomain = const {},
  });

  List<BootstrapCatalogItem> get allItems => [
        for (final s in sections) ...?(itemsByDomain[s.domain]),
      ];
}

class BootstrapSessionState {
  final String repoBaseUrl;
  final Map<String, BootstrapItemCheckpoint> checkpoints;
  final int updatedAtMs;

  const BootstrapSessionState({
    this.repoBaseUrl = '',
    this.checkpoints = const {},
    this.updatedAtMs = 0,
  });

  int get totalCount => checkpoints.length;
  int get completedCount => checkpoints.values.where((c) => c.status == BootstrapTaskStatus.completed).length;
  int get failedCount => checkpoints.values.where((c) => c.status == BootstrapTaskStatus.failed).length;
  bool get hasResumableWork => checkpoints.values.any((c) => c.status.isResumable);
  bool get hasCompletedWork => completedCount > 0;

  String toJsonString() => jsonEncode({
        'repoBaseUrl': repoBaseUrl,
        'updatedAtMs': updatedAtMs,
        'checkpoints': [for (final c in checkpoints.values) c.toJson()],
      });

  factory BootstrapSessionState.fromJsonString(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return const BootstrapSessionState();
    final map = <String, BootstrapItemCheckpoint>{};
    if (decoded['checkpoints'] is List) {
      for (final rawCp in decoded['checkpoints'] as List) {
        if (rawCp is! Map) continue;
        final cp = BootstrapItemCheckpoint.fromJson(Map<String, dynamic>.from(rawCp));
        if (cp.itemId.isNotEmpty) map[cp.itemId] = cp;
      }
    }
    return BootstrapSessionState(
      repoBaseUrl: '${decoded['repoBaseUrl'] ?? ''}'.trim(),
      checkpoints: map,
      updatedAtMs: (decoded['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}
