int _asInt(dynamic v, [int fallback = 0]) {
  if (v == null) return fallback;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString().trim()) ?? fallback;
}

class CloudSharePasswordRequiredException implements Exception {
  final String shareCode;
  final CloudSharePublicMeta? meta;

  CloudSharePasswordRequiredException(this.shareCode, {this.meta});

  @override
  String toString() => '该分享文件受密码保护，请输入提取密码';
}

class CloudShareFileEntry {
  final int id;
  final String fileType;
  final String? appId;
  final String title;
  final String? summary;
  final String initialShareCode;
  final String activeShareCode;
  final String shareUri;
  final bool passwordProtected;
  final String? expireAt;
  final bool expired;
  final int rawSizeBytes;
  final int billedSizeBytes;
  final int downloadCount;
  final int resetCount;
  final String? updatedAt;
  final String visibility;
  final String category;
  final int authorPrice;
  final int totalInkCost;
  final int likeCount;
  final int commentCount;
  final bool staleWarning;
  final int staleDays;

  const CloudShareFileEntry({
    required this.id,
    required this.fileType,
    this.appId,
    required this.title,
    this.summary,
    required this.initialShareCode,
    required this.activeShareCode,
    required this.shareUri,
    required this.passwordProtected,
    this.expireAt,
    required this.expired,
    required this.rawSizeBytes,
    required this.billedSizeBytes,
    required this.downloadCount,
    required this.resetCount,
    this.updatedAt,
    this.visibility = 'PRIVATE',
    this.category = 'tool',
    this.authorPrice = 0,
    this.totalInkCost = 1,
    this.likeCount = 0,
    this.commentCount = 0,
    this.staleWarning = false,
    this.staleDays = 0,
  });

  factory CloudShareFileEntry.fromJson(Map<String, dynamic> j) {
    final authorPrice = _asInt(j['authorPrice']);
    final rawTotal = _asInt(j['totalInkCost'], authorPrice + 1);
    return CloudShareFileEntry(
      id: _asInt(j['id']),
      fileType: j['fileType']?.toString() ?? 'NATIVE_RULE',
      appId: j['appId']?.toString(),
      title: j['title']?.toString() ?? '未命名文件',
      summary: j['summary']?.toString(),
      initialShareCode: j['initialShareCode']?.toString() ?? '',
      activeShareCode: j['activeShareCode']?.toString() ?? '',
      shareUri: j['shareUri']?.toString() ?? 'dccloud://${j['activeShareCode'] ?? ''}',
      passwordProtected: j['passwordProtected'] == true,
      expireAt: j['expireAt']?.toString(),
      expired: j['expired'] == true,
      rawSizeBytes: _asInt(j['rawSizeBytes']),
      billedSizeBytes: _asInt(j['billedSizeBytes']),
      downloadCount: _asInt(j['downloadCount']),
      resetCount: _asInt(j['resetCount']),
      updatedAt: j['updatedAt']?.toString(),
      visibility: j['visibility']?.toString() ?? 'PRIVATE',
      category: j['category']?.toString() ?? 'tool',
      authorPrice: authorPrice,
      totalInkCost: rawTotal > 0 ? rawTotal : (authorPrice + 1),
      likeCount: _asInt(j['likeCount']),
      commentCount: _asInt(j['commentCount']),
      staleWarning: j['staleWarning'] == true,
      staleDays: _asInt(j['staleDays']),
    );
  }
}

class CloudShareDriveSummary {
  final int usedBytes;
  final int quotaBytes;
  final int remainingBytes;
  final bool quotaEnabled;
  final bool overQuota;
  final bool inviteRedeemed;
  final String? quotaExpireAt;
  final int uploadMinBytesPerSec;
  final int uploadMaxBytesPerSec;
  final List<CloudShareFileEntry> files;

  const CloudShareDriveSummary({
    required this.usedBytes,
    required this.quotaBytes,
    required this.remainingBytes,
    required this.quotaEnabled,
    this.overQuota = false,
    this.inviteRedeemed = false,
    this.quotaExpireAt,
    this.uploadMinBytesPerSec = 256 * 1024,
    this.uploadMaxBytesPerSec = 512 * 1024,
    required this.files,
  });

  factory CloudShareDriveSummary.fromJson(Map<String, dynamic> j) {
    final rawFiles = j['files'] is List ? j['files'] as List : const [];
    final parsedMax = _asInt(j['uploadMaxBytesPerSec'], 512 * 1024);
    final parsedMin = _asInt(j['uploadMinBytesPerSec'], 256 * 1024);
    final safeMax = parsedMax > 0 ? parsedMax : 512 * 1024;
    final safeMin = (parsedMin > 0 && parsedMin <= safeMax) ? parsedMin : safeMax;
    return CloudShareDriveSummary(
      usedBytes: _asInt(j['usedBytes']),
      quotaBytes: _asInt(j['quotaBytes']),
      remainingBytes: _asInt(j['remainingBytes']),
      quotaEnabled: j['quotaEnabled'] == true,
      overQuota: j['overQuota'] == true,
      inviteRedeemed: j['inviteRedeemed'] == true,
      quotaExpireAt: j['quotaExpireAt']?.toString(),
      uploadMinBytesPerSec: safeMin,
      uploadMaxBytesPerSec: safeMax,
      files: rawFiles
          .whereType<Map>()
          .map((e) => CloudShareFileEntry.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}

class CloudSharePublicMeta {
  final String fileType;
  final String? appId;
  final String title;
  final String? summary;
  final String? ownerUsername;
  final String shareCode;
  final bool passwordProtected;
  final String? expireAt;
  final bool expired;
  final int rawSizeBytes;
  final int billedSizeBytes;
  final int downloadCount;
  final int? ownerUserId;
  final String visibility;
  final String category;
  final int authorPrice;
  final int totalInkCost;
  final bool staleWarning;
  final int staleDays;

  const CloudSharePublicMeta({
    required this.fileType,
    this.appId,
    required this.title,
    this.summary,
    this.ownerUsername,
    required this.shareCode,
    required this.passwordProtected,
    this.expireAt,
    required this.expired,
    required this.rawSizeBytes,
    required this.billedSizeBytes,
    required this.downloadCount,
    this.ownerUserId,
    this.visibility = 'PRIVATE',
    this.category = 'tool',
    this.authorPrice = 0,
    this.totalInkCost = 1,
    this.staleWarning = false,
    this.staleDays = 0,
  });

  factory CloudSharePublicMeta.fromJson(Map<String, dynamic> j) => CloudSharePublicMeta(
        fileType: j['fileType']?.toString() ?? 'NATIVE_RULE',
        appId: j['appId']?.toString(),
        title: j['title']?.toString() ?? '云空间分享文件',
        summary: j['summary']?.toString(),
        ownerUsername: j['ownerUsername']?.toString(),
        shareCode: j['shareCode']?.toString() ?? '',
        passwordProtected: j['passwordProtected'] == true,
        expireAt: j['expireAt']?.toString(),
        expired: j['expired'] == true,
        rawSizeBytes: _asInt(j['rawSizeBytes']),
        billedSizeBytes: _asInt(j['billedSizeBytes']),
        downloadCount: _asInt(j['downloadCount']),
        ownerUserId: j['ownerUserId'] is num ? (j['ownerUserId'] as num).toInt() : null,
        visibility: j['visibility']?.toString() ?? 'PRIVATE',
        category: j['category']?.toString() ?? 'tool',
        authorPrice: _asInt(j['authorPrice']),
        totalInkCost: _asInt(j['totalInkCost'], _asInt(j['authorPrice']) + 1),
        staleWarning: j['staleWarning'] == true,
        staleDays: _asInt(j['staleDays']),
      );
}

class CloudSharePullResult {
  final int fileId;
  final String fileType;
  final String? appId;
  final String title;
  final String? summary;
  final String? ownerUsername;
  final String shareCode;
  final String contentFormat;
  final String? contentText;
  final String? contentBase64;
  final int rawSizeBytes;
  final int billedSizeBytes;
  final String? deliveryMode;
  final String? downloadUrl;
  final String? compression;
  final int inkCharged;
  final bool unlockedByMe;
  final bool staleWarning;
  final int staleDays;

  const CloudSharePullResult({
    required this.fileId,
    required this.fileType,
    this.appId,
    required this.title,
    this.summary,
    this.ownerUsername,
    required this.shareCode,
    required this.contentFormat,
    this.contentText,
    this.contentBase64,
    this.rawSizeBytes = 0,
    this.billedSizeBytes = 0,
    this.deliveryMode,
    this.downloadUrl,
    this.compression,
    this.inkCharged = 0,
    this.unlockedByMe = false,
    this.staleWarning = false,
    this.staleDays = 0,
  });

  factory CloudSharePullResult.fromJson(Map<String, dynamic> j) => CloudSharePullResult(
        fileId: _asInt(j['fileId']),
        fileType: j['fileType']?.toString() ?? 'NATIVE_RULE',
        appId: j['appId']?.toString(),
        title: j['title']?.toString() ?? '云空间规则',
        summary: j['summary']?.toString(),
        ownerUsername: j['ownerUsername']?.toString(),
        shareCode: j['shareCode']?.toString() ?? '',
        contentFormat: j['contentFormat']?.toString() ?? 'DEEPAPP_JSON',
        contentText: j['contentText']?.toString(),
        contentBase64: j['contentBase64']?.toString(),
        rawSizeBytes: _asInt(j['rawSizeBytes']),
        billedSizeBytes: _asInt(j['billedSizeBytes']),
        deliveryMode: j['deliveryMode']?.toString(),
        downloadUrl: j['downloadUrl']?.toString(),
        compression: j['compression']?.toString(),
        inkCharged: _toPullInt(j['inkCharged']),
        unlockedByMe: j['unlockedByMe'] == true,
        staleWarning: j['staleWarning'] == true,
        staleDays: _toPullInt(j['staleDays']),
      );
}

int _toPullInt(dynamic v) => v is num ? v.toInt() : int.tryParse(v?.toString() ?? '') ?? 0;
