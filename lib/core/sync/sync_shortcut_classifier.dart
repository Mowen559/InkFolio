import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../../domain/models/rule.dart';

/// 规则云端同步互斥状态（6 态，避免死锁与重转循环）
enum RuleSyncState {
  syncedRef('SYNCED_REF'),
  localOnly('LOCAL_ONLY'),
  oversized('OVERSIZED'),
  expiredNeedsFix('EXPIRED_NEEDS_FIX'),
  evicted('EVICTED'),
  deleted('DELETED');

  const RuleSyncState(this.wire);
  final String wire;

  static RuleSyncState fromWire(String? raw) {
    final normalized = (raw ?? '').trim().toUpperCase();
    for (final s in values) {
      if (s.wire == normalized) return s;
    }
    return RuleSyncState.localOnly;
  }
}

/// 未同步/不可转短口令原因枚举
enum RuleSyncReason {
  none('NONE'),
  sizeLimit('SIZE_LIMIT'),
  localDep('LOCAL_DEP'),
  privateOnly('PRIVATE'),
  noRef('NO_REF'),
  remote404('REMOTE_404'),
  quota('QUOTA');

  const RuleSyncReason(this.wire);
  final String wire;

  static RuleSyncReason fromWire(String? raw) {
    final normalized = (raw ?? '').trim().toUpperCase();
    for (final r in values) {
      if (r.wire == normalized) return r;
    }
    return RuleSyncReason.none;
  }
}

/// 本地独立短口令索引项（不污染 HikerRule 导出字段）
class SyncShortcutEntry {
  final String key;
  final String title;
  final String contentHash;
  final String syncedHash;
  final String originKind; // dccloud | market | sub_url | cloud_paste | none
  final String originCode;
  final RuleSyncState state;
  final RuleSyncReason reason;
  final bool webdavBackedUp;
  final bool pinned;
  final bool recoveredOnce;
  final int lastUsedAt;
  final int evictedAt;
  final int updatedAt;

  const SyncShortcutEntry({
    required this.key,
    required this.title,
    required this.contentHash,
    this.syncedHash = '',
    this.originKind = 'none',
    this.originCode = '',
    required this.state,
    this.reason = RuleSyncReason.none,
    this.webdavBackedUp = false,
    this.pinned = false,
    this.recoveredOnce = false,
    this.lastUsedAt = 0,
    this.evictedAt = 0,
    this.updatedAt = 0,
  });

  bool get isCloudRecoverable =>
      state == RuleSyncState.syncedRef && originCode.isNotEmpty;

  SyncShortcutEntry copyWith({
    String? title,
    String? contentHash,
    String? syncedHash,
    String? originKind,
    String? originCode,
    RuleSyncState? state,
    RuleSyncReason? reason,
    bool? webdavBackedUp,
    bool? pinned,
    bool? recoveredOnce,
    int? lastUsedAt,
    int? evictedAt,
    int? updatedAt,
  }) =>
      SyncShortcutEntry(
        key: key,
        title: title ?? this.title,
        contentHash: contentHash ?? this.contentHash,
        syncedHash: syncedHash ?? this.syncedHash,
        originKind: originKind ?? this.originKind,
        originCode: originCode ?? this.originCode,
        state: state ?? this.state,
        reason: reason ?? this.reason,
        webdavBackedUp: webdavBackedUp ?? this.webdavBackedUp,
        pinned: pinned ?? this.pinned,
        recoveredOnce: recoveredOnce ?? this.recoveredOnce,
        lastUsedAt: lastUsedAt ?? this.lastUsedAt,
        evictedAt: evictedAt ?? this.evictedAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, dynamic> toCloudJson() => {
        'key': key,
        'title': title,
        'originKind': originKind,
        'originCode': originCode,
        'contentHash': contentHash,
        'state': state.wire,
        'pinned': pinned,
        'lastUsedAt': lastUsedAt,
        'updatedAt': updatedAt,
      };

  Map<String, dynamic> toLocalJson() => {
        ...toCloudJson(),
        'syncedHash': syncedHash,
        'reason': reason.wire,
        'webdavBackedUp': webdavBackedUp,
        'recoveredOnce': recoveredOnce,
        'evictedAt': evictedAt,
      };

  factory SyncShortcutEntry.fromJson(Map<String, dynamic> json) =>
      SyncShortcutEntry(
        key: '${json['key'] ?? ''}'.trim(),
        title: '${json['title'] ?? ''}',
        contentHash: '${json['contentHash'] ?? ''}',
        syncedHash: '${json['syncedHash'] ?? json['contentHash'] ?? ''}',
        originKind: '${json['originKind'] ?? 'none'}',
        originCode: '${json['originCode'] ?? ''}',
        state: RuleSyncState.fromWire(json['state']?.toString()),
        reason: RuleSyncReason.fromWire(json['reason']?.toString()),
        webdavBackedUp: json['webdavBackedUp'] == true,
        pinned: json['pinned'] == true,
        recoveredOnce: json['recoveredOnce'] == true,
        lastUsedAt: (json['lastUsedAt'] as num?)?.toInt() ?? 0,
        evictedAt: (json['evictedAt'] as num?)?.toInt() ?? 0,
        updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      );
}

/// 静态规则哈希与分流分类器（严禁把运行期缓存/统计计入哈希，严禁静默外传未知本地规则）
class SyncShortcutClassifier {
  SyncShortcutClassifier._();

  static const int maxShortcutRawBytes = 64 * 1024;
  static const int maxHistoryItems = 200;
  static const int maxPicUrlLength = 512;
  static const int tombstoneRetentionMs = 30 * 24 * 3600 * 1000;

  static final RegExp _localDepPattern = RegExp(
    r'(?:hiker://files/|file://)',
    caseSensitive: false,
  );

  static final RegExp _sensitiveQueryPattern = RegExp(
    r'[?&](?:token|access_token|api_?key|key|secret|password|pwd|auth|sign|cookie)=',
    caseSensitive: false,
  );

  /// 检查来源短口令或订阅 URL 是否夹带私密鉴权参数（禁止明文写入云端 `rule_shortcuts_v1`）
  static bool hasSensitiveQueryParam(String? rawCode) =>
      rawCode != null && rawCode.isNotEmpty && _sensitiveQueryPattern.hasMatch(rawCode);

  /// 仅选取静态核心字段计算稳定哈希，剔除时间/缓存/统计字段
  static String computeStaticRuleHash(HikerRule rule) {
    final canonical = <String, dynamic>{
      'author': rule.author,
      'className': rule.className ?? '',
      'classUrl': rule.classUrl ?? '',
      'colType': rule.colType,
      'detailFindRule': rule.detailFindRule ?? '',
      'findRule': rule.findRule ?? '',
      'group': rule.group,
      'pages': rule.pages ?? '',
      'preRule': rule.preRule ?? '',
      'sdetailFindRule': rule.sdetailFindRule ?? '',
      'searchFind': rule.searchFind ?? '',
      'searchUrl': rule.searchUrl ?? '',
      'title': rule.title,
      'ua': rule.ua,
      'url': rule.url,
      'version': rule.version,
    };
    final digest = sha256.convert(utf8.encode(jsonEncode(canonical))).toString();
    return digest.substring(0, 16);
  }

  static bool hasLocalDependency(HikerRule rule) {
    for (final field in [
      rule.preRule,
      rule.findRule,
      rule.detailFindRule,
      rule.sdetailFindRule,
      rule.searchFind,
      rule.pages,
      rule.url,
    ]) {
      if (field != null && _localDepPattern.hasMatch(field)) return true;
    }
    return false;
  }

  /// 按确定性优先级对单条规则做分类（支持防重转、超限记忆、淘汰防复活）
  static SyncShortcutEntry classifyRule({
    required HikerRule rule,
    SyncShortcutEntry? previous,
    String? originKind,
    String? originCode,
    bool userMarkedPrivate = false,
    bool userMarkedLocalOnly = false,
    bool hasWebDav = false,
    bool hasQuotaHeadroom = true,
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final key = rule.id.trim().isNotEmpty ? rule.id.trim() : rule.title.trim();
    final hash = computeStaticRuleHash(rule);

    // 1. 淘汰防复活门禁：除非用户新近使用且当前有空余配额，否则保持 EVICTED
    if (previous != null &&
        previous.state == RuleSyncState.evicted &&
        previous.contentHash == hash &&
        !(previous.lastUsedAt > previous.evictedAt && hasQuotaHeadroom)) {
      return previous;
    }

    // 2. 已同步防重转门禁：hash 未变且已有有效引用，直接复用
    if (previous != null &&
        previous.state == RuleSyncState.syncedRef &&
        previous.syncedHash == hash &&
        previous.originCode.isNotEmpty) {
      return previous.copyWith(title: rule.title);
    }

    // 3. 超限记忆门禁：正文未改时不重复计算体积，仅同步 WebDAV 备份标记
    if (previous != null &&
        previous.state == RuleSyncState.oversized &&
        previous.contentHash == hash) {
      return previous.copyWith(
        title: rule.title,
        webdavBackedUp: hasWebDav ? previous.webdavBackedUp : false,
      );
    }

    if (userMarkedLocalOnly) {
      return SyncShortcutEntry(
        key: key,
        title: rule.title,
        contentHash: hash,
        state: RuleSyncState.localOnly,
        reason: RuleSyncReason.noRef,
        pinned: previous?.pinned ?? false,
        lastUsedAt: previous?.lastUsedAt ?? now,
        updatedAt: now,
      );
    }

    if (userMarkedPrivate) {
      return SyncShortcutEntry(
        key: key,
        title: rule.title,
        contentHash: hash,
        state: RuleSyncState.localOnly,
        reason: RuleSyncReason.privateOnly,
        webdavBackedUp: hasWebDav && (previous?.webdavBackedUp ?? false),
        pinned: previous?.pinned ?? false,
        lastUsedAt: previous?.lastUsedAt ?? now,
        updatedAt: now,
      );
    }

    // 4. 体积与本地依赖判定（严格排除本地引用，避免换机缺文件报错）
    final rawSize = utf8.encode(jsonEncode(rule.toMap())).length;
    if (rawSize > maxShortcutRawBytes) {
      return SyncShortcutEntry(
        key: key,
        title: rule.title,
        contentHash: hash,
        state: RuleSyncState.oversized,
        reason: RuleSyncReason.sizeLimit,
        webdavBackedUp: hasWebDav && (previous?.webdavBackedUp ?? false),
        pinned: previous?.pinned ?? false,
        lastUsedAt: previous?.lastUsedAt ?? now,
        updatedAt: now,
      );
    }

    if (hasLocalDependency(rule)) {
      return SyncShortcutEntry(
        key: key,
        title: rule.title,
        contentHash: hash,
        state: RuleSyncState.oversized,
        reason: RuleSyncReason.localDep,
        webdavBackedUp: hasWebDav && (previous?.webdavBackedUp ?? false),
        pinned: previous?.pinned ?? false,
        lastUsedAt: previous?.lastUsedAt ?? now,
        updatedAt: now,
      );
    }

    // 5. 自带有效来源引用（dccloud:// / market / sub_url / 原短口令）直接复用，0 次转码
    // 若来源 URL 含私密查询参数（token/key/secret/pwd/sign/cookie 等），严禁明文上云
    final effCode = (originCode ?? previous?.originCode ?? '').trim();
    final effKind = (originKind ?? previous?.originKind ?? 'none').trim();
    if (effCode.isNotEmpty && hasSensitiveQueryParam(effCode)) {
      return SyncShortcutEntry(
        key: key,
        title: rule.title,
        contentHash: hash,
        state: RuleSyncState.localOnly,
        reason: RuleSyncReason.privateOnly,
        webdavBackedUp: hasWebDav && (previous?.webdavBackedUp ?? false),
        pinned: previous?.pinned ?? false,
        lastUsedAt: previous?.lastUsedAt ?? now,
        updatedAt: now,
      );
    }
    if (effCode.isNotEmpty && effKind != 'none') {
      return SyncShortcutEntry(
        key: key,
        title: rule.title,
        contentHash: hash,
        syncedHash: hash,
        originKind: effKind,
        originCode: effCode,
        state: RuleSyncState.syncedRef,
        reason: RuleSyncReason.none,
        pinned: previous?.pinned ?? false,
        recoveredOnce: previous?.recoveredOnce ?? false,
        lastUsedAt: previous?.lastUsedAt ?? now,
        updatedAt: now,
      );
    }

    // 6. 无来源本地规则默认留本地（不静默上传至第三方 PasteMe/cmd.im）
    return SyncShortcutEntry(
      key: key,
      title: rule.title,
      contentHash: hash,
      state: RuleSyncState.localOnly,
      reason: RuleSyncReason.noRef,
      pinned: previous?.pinned ?? false,
      lastUsedAt: previous?.lastUsedAt ?? now,
      updatedAt: now,
    );
  }

  /// 按 key 执行 LWW 合并（保留较新 DELETED 墓碑与 EVICTED 标记）
  static List<SyncShortcutEntry> mergeShortcutEntries(
    List<SyncShortcutEntry> local,
    List<SyncShortcutEntry> remote, {
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final merged = <String, SyncShortcutEntry>{};
    for (final e in [...local, ...remote]) {
      if (e.key.isEmpty) continue;
      if (e.state == RuleSyncState.deleted &&
          e.updatedAt > 0 &&
          now - e.updatedAt > tombstoneRetentionMs) {
        continue;
      }
      final prev = merged[e.key];
      if (prev == null || e.updatedAt >= prev.updatedAt) {
        merged[e.key] = e;
      }
    }
    return merged.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  /// 合并精简历史（按 id 去重 -> 取 updatedAt 更新者 -> 过滤非法 picUrl -> 截断 200 条）
  static List<Map<String, dynamic>> mergeRecentHistory(
    List<Map<String, dynamic>> local,
    List<Map<String, dynamic>> remote, {
    int limit = maxHistoryItems,
  }) {
    final dedup = <String, Map<String, dynamic>>{};
    for (final raw in [...local, ...remote]) {
      final ruleTitle = '${raw['ruleTitle'] ?? ''}'.trim();
      final detailUrl = '${raw['detailUrl'] ?? ''}'.trim();
      final id = '${raw['id'] ?? ''}'.trim().isNotEmpty
          ? '${raw['id']}'.trim()
          : '$ruleTitle::$detailUrl';
      if (id.isEmpty || id == '::') continue;
      final updatedAt = (raw['updatedAt'] as num?)?.toInt() ?? 0;
      final pic = '${raw['picUrl'] ?? ''}'.trim();
      final safePic = (pic.length <= maxPicUrlLength &&
              (pic.startsWith('http://') || pic.startsWith('https://')))
          ? pic
          : '';
      final normalized = <String, dynamic>{
        'id': id,
        'ruleTitle': ruleTitle,
        'title': '${raw['title'] ?? ''}',
        'episodeTitle': '${raw['episodeTitle'] ?? ''}',
        'detailUrl': detailUrl,
        if (safePic.isNotEmpty) 'picUrl': safePic,
        'mediaType': '${raw['mediaType'] ?? 'video'}',
        'progressMs': (raw['progressMs'] as num?)?.toInt() ?? 0,
        'durationMs': (raw['durationMs'] as num?)?.toInt() ?? 0,
        'updatedAt': updatedAt,
      };
      final prev = dedup[id];
      final prevTs = (prev?['updatedAt'] as num?)?.toInt() ?? 0;
      if (prev == null || updatedAt >= prevTs) {
        dedup[id] = normalized;
      }
    }
    final list = dedup.values.toList()
      ..sort((a, b) => ((b['updatedAt'] as num?)?.toInt() ?? 0)
          .compareTo((a['updatedAt'] as num?)?.toInt() ?? 0));
    return list.length > limit ? list.sublist(0, limit) : list;
  }
}
