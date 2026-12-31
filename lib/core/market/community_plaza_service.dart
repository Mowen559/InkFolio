import 'package:dio/dio.dart';
import '../auth/cloud_auth_service.dart';
import '../network/friendly_network_error.dart';
import 'cloud_share_drive_service.dart';
import 'ink_wallet_service.dart';

int _toInt(dynamic v, [int fallback = 0]) => v is num ? v.toInt() : int.tryParse(v?.toString() ?? '') ?? fallback;

class InkBalanceInsufficientException implements Exception {
  final String message;
  InkBalanceInsufficientException([this.message = '墨水余额不足，请先签到或公开分享规则获取墨水']);
  @override
  String toString() => message;
}

class PlazaRuleCard {
  final int id;
  final int ownerUserId;
  final String ownerUsername;
  final String? ownerAvatar;
  final String visibility;
  final String fileType;
  final String category;
  final String title;
  final String summary;
  final String activeShareCode;
  final String shareUri;
  final int authorPrice;
  final int totalInkCost;
  final int downloadCount;
  final int likeCount;
  final int commentCount;
  final int followerCount;
  final bool likedByMe;
  final bool followedByMe;
  final bool unlockedByMe;
  final bool ownedByMe;
  final bool staleWarning;
  final int staleDays;
  final String? lastContentUpdatedAt;
  final String moderationStatus;
  final String? moderationReason;

  const PlazaRuleCard({
    required this.id,
    required this.ownerUserId,
    required this.ownerUsername,
    this.ownerAvatar,
    required this.visibility,
    required this.fileType,
    required this.category,
    required this.title,
    required this.summary,
    required this.activeShareCode,
    required this.shareUri,
    required this.authorPrice,
    required this.totalInkCost,
    required this.downloadCount,
    required this.likeCount,
    required this.commentCount,
    required this.followerCount,
    required this.likedByMe,
    required this.followedByMe,
    required this.unlockedByMe,
    this.ownedByMe = false,
    required this.staleWarning,
    required this.staleDays,
    this.lastContentUpdatedAt,
    this.moderationStatus = 'APPROVED',
    this.moderationReason,
  });

  factory PlazaRuleCard.fromJson(Map<String, dynamic> j) {
    final authorPrice = _toInt(j['authorPrice']).clamp(0, 1 << 30);
    final rawTotal = _toInt(j['totalInkCost'], authorPrice + 1);
    return PlazaRuleCard(
      id: _toInt(j['id']),
      ownerUserId: _toInt(j['ownerUserId']),
      ownerUsername: j['ownerUsername']?.toString().trim().isNotEmpty == true
          ? j['ownerUsername'].toString().trim()
          : '用户#${_toInt(j['ownerUserId'])}',
      ownerAvatar: j['ownerAvatar']?.toString(),
      visibility: j['visibility']?.toString() ?? 'PUBLIC',
      fileType: j['fileType']?.toString() ?? 'SHORT_TOKEN',
      category: j['category']?.toString() ?? 'tool',
      title: j['title']?.toString() ?? '未命名规则',
      summary: j['summary']?.toString() ?? '',
      activeShareCode: j['activeShareCode']?.toString() ?? '',
      shareUri: j['shareUri']?.toString() ?? '',
      authorPrice: authorPrice,
      totalInkCost: rawTotal > 0 ? rawTotal : (authorPrice + 1),
      downloadCount: _toInt(j['downloadCount']),
      likeCount: _toInt(j['likeCount']),
      commentCount: _toInt(j['commentCount']),
      followerCount: _toInt(j['followerCount']),
      likedByMe: j['likedByMe'] == true,
      followedByMe: j['followedByMe'] == true,
      unlockedByMe: j['unlockedByMe'] == true,
      ownedByMe: j['ownedByMe'] == true,
      staleWarning: j['staleWarning'] == true,
      staleDays: _toInt(j['staleDays']),
      lastContentUpdatedAt: j['lastContentUpdatedAt']?.toString(),
      moderationStatus: j['moderationStatus']?.toString() ?? 'APPROVED',
      moderationReason: j['moderationReason']?.toString(),
    );
  }
}

class PublishShareOutcome {
  final CloudShareFileEntry file;
  final bool rewardGranted;
  final int rewardAmount;
  final String rewardNotice;
  final int dailyRewardsRemaining;

  const PublishShareOutcome({
    required this.file,
    required this.rewardGranted,
    required this.rewardAmount,
    required this.rewardNotice,
    required this.dailyRewardsRemaining,
  });

  factory PublishShareOutcome.fromJson(Map<String, dynamic> j) => PublishShareOutcome(
        file: CloudShareFileEntry.fromJson(Map<String, dynamic>.from(j['file'] as Map)),
        rewardGranted: j['rewardGranted'] == true,
        rewardAmount: _toInt(j['rewardAmount']),
        rewardNotice: j['rewardNotice']?.toString() ?? '',
        dailyRewardsRemaining: _toInt(j['dailyRewardsRemaining']),
      );
}

class PlazaCommentItem {
  final int id;
  final int authorUserId;
  final String? authorUsername;
  final String? authorAvatar;
  final int? replyToUserId;
  final String? replyToUsername;
  final int? rootId;
  final int? parentId;
  final String content;
  final int likeCount;
  final int replyCount;
  final String? createTime;

  const PlazaCommentItem({
    required this.id,
    required this.authorUserId,
    this.authorUsername,
    this.authorAvatar,
    this.replyToUserId,
    this.replyToUsername,
    this.rootId,
    this.parentId,
    required this.content,
    this.likeCount = 0,
    this.replyCount = 0,
    this.createTime,
  });

  factory PlazaCommentItem.fromJson(Map<String, dynamic> j) => PlazaCommentItem(
        id: _toInt(j['id']),
        authorUserId: _toInt(j['authorUserId']),
        authorUsername: j['authorUsername']?.toString(),
        authorAvatar: j['authorAvatar']?.toString(),
        replyToUserId: j['replyToUserId'] != null ? _toInt(j['replyToUserId']) : null,
        replyToUsername: j['replyToUsername']?.toString(),
        rootId: j['rootId'] != null ? _toInt(j['rootId']) : null,
        parentId: j['parentId'] != null ? _toInt(j['parentId']) : null,
        content: j['content']?.toString() ?? '',
        likeCount: _toInt(j['likeCount']),
        replyCount: _toInt(j['replyCount']),
        createTime: j['createTime']?.toString(),
      );
}

class PlazaCommentPage {
  final List<PlazaCommentItem> items;
  final String? nextCursorId;
  final int total;

  const PlazaCommentPage({
    required this.items,
    this.nextCursorId,
    this.total = 0,
  });

  bool get hasMore => nextCursorId != null && nextCursorId!.isNotEmpty;
}

class AuthorPlazaProfile {
  final int authorUserId;
  final String authorUsername;
  final String? authorAvatar;
  final String? gender;
  final int? age;
  final String? bio;
  final int followerCount;
  final int followingCount;
  final bool followedByMe;
  final int totalLikes;
  final List<PlazaRuleCard> rules;

  const AuthorPlazaProfile({
    required this.authorUserId,
    required this.authorUsername,
    this.authorAvatar,
    this.gender,
    this.age,
    this.bio,
    required this.followerCount,
    this.followingCount = 0,
    required this.followedByMe,
    required this.totalLikes,
    required this.rules,
  });

  factory AuthorPlazaProfile.fromJson(Map<String, dynamic> j) => AuthorPlazaProfile(
        authorUserId: _toInt(j['authorUserId']),
        authorUsername: j['authorUsername']?.toString() ?? '作者',
        authorAvatar: j['authorAvatar']?.toString(),
        gender: j['gender']?.toString(),
        age: j['age'] is num ? (j['age'] as num).toInt() : int.tryParse('${j['age'] ?? ''}'),
        bio: j['bio']?.toString(),
        followerCount: _toInt(j['followerCount']),
        followingCount: _toInt(j['followingCount']),
        followedByMe: j['followedByMe'] == true,
        totalLikes: _toInt(j['totalLikes']),
        rules: (j['rules'] is List ? j['rules'] as List : const [])
            .whereType<Map>()
            .map((e) => PlazaRuleCard.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

/// 社区插件市场：短口令投稿、广场发现、墨水导入与评论/点赞/关注服务
class CommunityPlazaService {
  CommunityPlazaService._();
  static final CommunityPlazaService instance = CommunityPlazaService._();

  static const String _plazaBase = '/api/v1/market/cloud-shares/plaza';

  Future<({List<PlazaRuleCard> records, int total})> fetchPlaza({
    String scope = 'all',
    String? category,
    String? keyword,
    String sort = 'latest',
    bool onlyFollowing = false,
    int pageNum = 1,
    int pageSize = 20,
  }) async {
    final auth = CloudAuthService.instance;
    final qp = <String, String>{
      'scope': scope,
      'sort': sort,
      'onlyFollowing': '$onlyFollowing',
      'pageNum': '$pageNum',
      'pageSize': '$pageSize',
      if (category != null && category.isNotEmpty && category != '全部' && category != 'all') 'category': category,
      if (keyword != null && keyword.trim().isNotEmpty) 'keyword': keyword.trim(),
    };
    final pathWithQuery = Uri(path: _plazaBase, queryParameters: qp).toString();
    final resp = auth.isLoggedIn
        ? await auth.executeAuthorizedRequest('GET', pathWithQuery)
        : await auth.dio.get('${auth.serverBaseUrl}$pathWithQuery');
    final data = Map<String, dynamic>.from(_unwrap(resp) as Map);
    final raw = data['records'] is List ? data['records'] as List : const [];
    return (
      records: raw.whereType<Map>().map((e) => PlazaRuleCard.fromJson(Map<String, dynamic>.from(e))).toList(),
      total: _toInt(data['total']),
    );
  }

  Future<AuthorPlazaProfile> fetchAuthorProfile(int authorUserId) async {
    final auth = CloudAuthService.instance;
    final path = '$_plazaBase/authors/$authorUserId';
    final resp = auth.isLoggedIn
        ? await auth.executeAuthorizedRequest('GET', path)
        : await auth.dio.get('${auth.serverBaseUrl}$path');
    return AuthorPlazaProfile.fromJson(Map<String, dynamic>.from(_unwrap(resp) as Map));
  }

  Future<PublishShareOutcome> publishShare({
    String fileType = 'SHORT_TOKEN',
    required String contentText,
    String? title,
    String? summary,
    required String visibility,
    String category = 'tool',
    int authorPrice = 0,
    String? password,
  }) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) throw Exception('请先登录云通行证后再发布规则');
    try {
      final resp = await auth.executeAuthorizedRequest('POST', '$_plazaBase/publish', data: {
        'fileType': fileType,
        'contentText': contentText,
        if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
        if (summary != null && summary.trim().isNotEmpty) 'summary': summary.trim(),
        'visibility': visibility,
        'category': category,
        'authorPrice': authorPrice,
        if (password != null && password.trim().isNotEmpty) 'password': password.trim(),
      });
      final outcome = PublishShareOutcome.fromJson(Map<String, dynamic>.from(_unwrap(resp) as Map));
      if (outcome.rewardGranted) {
        await InkWalletService.instance.fetchMySummary();
      }
      return outcome;
    } on DioException catch (e) {
      throw Exception(_extractMsg(e));
    }
  }

  Future<PublishShareOutcome> updateShareSettings(
    int fileId, {
    String? visibility,
    String? category,
    int? authorPrice,
    String? newContentText,
    bool refreshStaleness = false,
  }) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) throw Exception('请先登录云通行证');
    try {
      final resp = await auth.executeAuthorizedRequest('PATCH', '$_plazaBase/$fileId/settings', data: {
        if (visibility != null) 'visibility': visibility,
        if (category != null) 'category': category,
        if (authorPrice != null) 'authorPrice': authorPrice,
        if (newContentText != null && newContentText.trim().isNotEmpty) 'newContentText': newContentText.trim(),
        'refreshStaleness': refreshStaleness,
      });
      final outcome = PublishShareOutcome.fromJson(Map<String, dynamic>.from(_unwrap(resp) as Map));
      if (outcome.rewardGranted) {
        await InkWalletService.instance.fetchMySummary();
      }
      return outcome;
    } on DioException catch (e) {
      throw Exception(_extractMsg(e));
    }
  }

  Future<CloudSharePullResult> pullPlazaRule(int fileId) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) throw Exception('请先登录云通行证后再导入规则');
    try {
      final resp = await auth.executeAuthorizedRequest('POST', '$_plazaBase/$fileId/pull', data: const {});
      final pulled = CloudSharePullResult.fromJson(Map<String, dynamic>.from(_unwrap(resp) as Map));
      final hydrated = await CloudShareDriveService.hydrateDirectDownloadIfNeeded(pulled);
      if (hydrated.inkCharged > 0) {
        await InkWalletService.instance.fetchMySummary();
      }
      return hydrated;
    } on DioException catch (e) {
      final mapped = _mapPullError(e);
      throw mapped;
    }
  }

  Future<PlazaCommentPage> fetchCommentsPage(
    int fileId, {
    int size = 30,
    int? rootId,
    String? cursorId,
  }) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) return const PlazaCommentPage(items: []);
    final pathWithQuery = Uri(
      path: '/api/v1/social/comments',
      queryParameters: {
        'targetType': 'CLOUD_RULE_SHARE',
        'targetId': '$fileId',
        'size': '$size',
        if (rootId != null) 'rootId': '$rootId',
        if (cursorId != null && cursorId.isNotEmpty) 'cursorId': cursorId,
      },
    ).toString();
    final resp = await auth.executeAuthorizedRequest('GET', pathWithQuery);
    final data = _unwrap(resp);
    final dynamic rawList = data is List
        ? data
        : (data is Map ? (data['list'] ?? data['records'] ?? data['items']) : null);
    final items = (rawList is List)
        ? rawList.whereType<Map>().map((e) => PlazaCommentItem.fromJson(Map<String, dynamic>.from(e))).toList()
        : const <PlazaCommentItem>[];
    final nextCursor = data is Map ? data['nextCursorId']?.toString() : null;
    final total = data is Map ? _toInt(data['total'], items.length) : items.length;
    return PlazaCommentPage(
      items: items,
      nextCursorId: (nextCursor != null && nextCursor.isNotEmpty) ? nextCursor : null,
      total: total,
    );
  }

  Future<List<PlazaCommentItem>> fetchComments(int fileId, {int size = 30, int? rootId, String? cursorId}) async =>
      (await fetchCommentsPage(fileId, size: size, rootId: rootId, cursorId: cursorId)).items;

  Future<PlazaCommentPage> fetchCommentRepliesPage(int fileId, int rootId, {int size = 50, String? cursorId}) =>
      fetchCommentsPage(fileId, size: size, rootId: rootId, cursorId: cursorId);

  Future<List<PlazaCommentItem>> fetchCommentReplies(int fileId, int rootId, {int size = 50}) =>
      fetchComments(fileId, size: size, rootId: rootId);

  Future<void> deletePlazaShare(int fileId) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) throw Exception('请先登录云通行证');
    try {
      final resp = await auth.executeAuthorizedRequest('DELETE', '$_plazaBase/$fileId');
      _unwrap(resp);
    } on DioException catch (e) {
      throw Exception(_extractMsg(e));
    }
  }

  Future<String> reportPlazaShare(int fileId, {required String reasonCategory, String? reasonDetail}) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) throw Exception('请先登录云通行证后再举报');
    try {
      final resp = await auth.executeAuthorizedRequest('POST', '$_plazaBase/$fileId/report', data: {
        'reasonCategory': reasonCategory,
        if (reasonDetail != null && reasonDetail.trim().isNotEmpty) 'reasonDetail': reasonDetail.trim(),
      });
      final data = _unwrap(resp);
      return (data is Map ? data['message']?.toString() : null) ?? '举报已提交';
    } on DioException catch (e) {
      throw Exception(_extractMsg(e));
    }
  }

  Future<void> deleteComment(int commentId) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) throw Exception('请先登录云通行证');
    await auth.executeAuthorizedRequest('DELETE', '/api/v1/social/comments/$commentId');
  }

  Future<void> publishComment(int fileId, int ownerUserId, String content, {int? parentId}) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) throw Exception('请先登录云通行证后再评论');
    await auth.executeAuthorizedRequest('POST', '/api/v1/social/comments', data: {
      'targetType': 'CLOUD_RULE_SHARE',
      'targetId': '$fileId',
      'ownerUserId': ownerUserId,
      'content': content.trim(),
      if (parentId != null) 'parentId': parentId,
    });
  }

  Future<void> toggleLike(int fileId, int ownerUserId, bool like) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) throw Exception('请先登录云通行证后再点赞');
    await auth.executeAuthorizedRequest('POST', '/api/v1/social/relations/like', data: {
      'targetType': 'CLOUD_RULE_SHARE',
      'targetId': '$fileId',
      'targetOwnerId': ownerUserId,
      'action': like,
    });
  }

  Future<void> toggleFollow(int authorUserId, bool follow) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) throw Exception('请先登录云通行证后再关注作者');
    await auth.executeAuthorizedRequest('POST', '/api/v1/social/relations/follow', data: {
      'targetType': 'USER',
      'targetId': '$authorUserId',
      'targetOwnerId': authorUserId,
      'action': follow,
    });
  }

  static dynamic _unwrap(Response<dynamic>? resp) {
    final body = resp?.data;
    if (body is Map) {
      final code = body['code']?.toString();
      if (code == 'INK_BALANCE_INSUFFICIENT') {
        throw InkBalanceInsufficientException((body['message'] ?? body['msg'])?.toString() ?? '墨水余额不足');
      }
      if (code != null && code != '200') {
        throw Exception((body['message'] ?? body['msg'])?.toString() ?? '请求失败');
      }
      if (body.containsKey('data')) return body['data'];
    }
    return body;
  }

  static Object _mapPullError(DioException e) {
    final d = e.response?.data;
    if (d is Map && d['code']?.toString() == 'INK_BALANCE_INSUFFICIENT') {
      return InkBalanceInsufficientException((d['message'] ?? d['msg'])?.toString() ?? '墨水余额不足');
    }
    return Exception(_extractMsg(e));
  }

  static String _extractMsg(DioException e) =>
      FriendlyNetworkError.formatDio(e, fallback: '网络请求失败，请稍后重试');
}
