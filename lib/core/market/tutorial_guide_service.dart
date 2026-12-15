import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../auth/cloud_auth_service.dart';

class TutorialPolicy {
  final bool allowUserShare;
  final bool requireAdminAudit;
  final bool showBuiltinGuide;
  final bool showVideoGuides;

  const TutorialPolicy({
    this.allowUserShare = true,
    this.requireAdminAudit = false,
    this.showBuiltinGuide = true,
    this.showVideoGuides = true,
  });

  factory TutorialPolicy.fromJson(Map<String, dynamic> j) => TutorialPolicy(
        allowUserShare: j['allowUserShare'] != false,
        requireAdminAudit: j['requireAdminAudit'] == true,
        showBuiltinGuide: j['showBuiltinGuide'] != false,
        showVideoGuides: j['showVideoGuides'] != false,
      );
}

class TutorialGuideItem {
  final int id;
  final int ownerUserId;
  final String ownerUsername;
  final String? ownerAvatar;
  final bool official;
  final bool pinned;
  final String status;
  final String title;
  final String category;
  final String summary;
  final String videoUrl;
  final String platform;
  final String durationText;
  final int likeCount;
  final bool likedByMe;
  final bool ownedByMe;

  const TutorialGuideItem({
    required this.id,
    required this.ownerUserId,
    required this.ownerUsername,
    this.ownerAvatar,
    required this.official,
    required this.pinned,
    required this.status,
    required this.title,
    required this.category,
    required this.summary,
    required this.videoUrl,
    required this.platform,
    required this.durationText,
    required this.likeCount,
    required this.likedByMe,
    required this.ownedByMe,
  });

  factory TutorialGuideItem.fromJson(Map<String, dynamic> j) => TutorialGuideItem(
        id: _toInt(j['id']),
        ownerUserId: _toInt(j['ownerUserId']),
        ownerUsername: (j['ownerUsername'] ?? '').toString().trim().isNotEmpty
            ? j['ownerUsername'].toString().trim()
            : '用户 #${_toInt(j['ownerUserId'])}',
        ownerAvatar: j['ownerAvatar']?.toString(),
        official: j['official'] == true,
        pinned: j['pinned'] == true,
        status: (j['status'] ?? 'PUBLISHED').toString(),
        title: (j['title'] ?? '').toString(),
        category: (j['category'] ?? 'getting_started').toString(),
        summary: (j['summary'] ?? '').toString(),
        videoUrl: (j['videoUrl'] ?? '').toString(),
        platform: (j['platform'] ?? 'WEB').toString(),
        durationText: (j['durationText'] ?? '').toString(),
        likeCount: _toInt(j['likeCount']),
        likedByMe: j['likedByMe'] == true,
        ownedByMe: j['ownedByMe'] == true,
      );

  TutorialGuideItem copyWith({int? likeCount, bool? likedByMe}) => TutorialGuideItem(
        id: id,
        ownerUserId: ownerUserId,
        ownerUsername: ownerUsername,
        ownerAvatar: ownerAvatar,
        official: official,
        pinned: pinned,
        status: status,
        title: title,
        category: category,
        summary: summary,
        videoUrl: videoUrl,
        platform: platform,
        durationText: durationText,
        likeCount: likeCount ?? this.likeCount,
        likedByMe: likedByMe ?? this.likedByMe,
        ownedByMe: ownedByMe,
      );

  static int _toInt(dynamic v) => v is num ? v.toInt() : int.tryParse('${v ?? 0}') ?? 0;
}

class TutorialPageResult {
  final TutorialPolicy policy;
  final List<TutorialGuideItem> records;
  final int total;

  const TutorialPageResult({
    this.policy = const TutorialPolicy(),
    this.records = const [],
    this.total = 0,
  });
}

class TutorialGuideService extends ChangeNotifier {
  TutorialGuideService._();
  static final TutorialGuideService instance = TutorialGuideService._();

  static final RegExp _bvidRegex = RegExp(r'^BV[0-9A-Za-z]{8,14}$');

  static String? normalizeVideoInput(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return null;
    if (_bvidRegex.hasMatch(s)) return 'https://www.bilibili.com/video/$s';
    final uri = Uri.tryParse(s);
    if (uri == null || uri.host.trim().isEmpty) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    return s;
  }

  Future<TutorialPageResult> fetchPublic({
    String scope = 'all',
    String? category,
    String? keyword,
    int pageNum = 1,
    int pageSize = 30,
  }) async {
    final auth = CloudAuthService.instance;
    final qp = <String, String>{
      'scope': scope,
      'pageNum': '$pageNum',
      'pageSize': '$pageSize',
      if (category != null && category.isNotEmpty && category != 'all') 'category': category,
      if (keyword != null && keyword.trim().isNotEmpty) 'keyword': keyword.trim(),
    };
    final path = Uri(path: '/api/v1/market/tutorials/public', queryParameters: qp).toString();
    final resp = auth.isLoggedIn
        ? await auth.executeAuthorizedRequest('GET', path)
        : await auth.dio.get('${auth.serverBaseUrl}$path');
    final raw = _unwrap(resp);
    if (raw is! Map) return const TutorialPageResult();
    final map = Map<String, dynamic>.from(raw);
    final policy = map['policy'] is Map
        ? TutorialPolicy.fromJson(Map<String, dynamic>.from(map['policy'] as Map))
        : const TutorialPolicy();
    final records = (map['records'] is List ? map['records'] as List : const [])
        .whereType<Map>()
        .map((e) => TutorialGuideItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final total = map['total'] is num ? (map['total'] as num).toInt() : records.length;
    return TutorialPageResult(policy: policy, records: records, total: total);
  }

  Future<TutorialGuideItem> shareTutorial({
    required String title,
    required String category,
    required String videoUrl,
    String summary = '',
    String durationText = '',
  }) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) throw Exception('请先登录云通行证后再分享教程');
    final resp = await auth.executeAuthorizedRequest(
      'POST',
      '/api/v1/market/tutorials/share',
      data: {
        'title': title.trim(),
        'category': category,
        'videoUrl': normalizeVideoInput(videoUrl) ?? videoUrl.trim(),
        'summary': summary.trim(),
        'durationText': durationText.trim(),
      },
    );
    return TutorialGuideItem.fromJson(Map<String, dynamic>.from(_unwrap(resp) as Map));
  }

  Future<void> deleteMyTutorial(int id) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) throw Exception('请先登录云通行证');
    await auth.executeAuthorizedRequest('DELETE', '/api/v1/market/tutorials/$id');
  }

  Future<({bool liked, int likeCount})> toggleLike(int id) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) throw Exception('请先登录云通行证后再点赞');
    final resp = await auth.executeAuthorizedRequest('POST', '/api/v1/market/tutorials/$id/like', data: const {});
    final data = Map<String, dynamic>.from(_unwrap(resp) as Map);
    return (liked: data['liked'] == true, likeCount: TutorialGuideItem._toInt(data['likeCount']));
  }

  dynamic _unwrap(Response? resp) {
    if (resp == null) return null;
    final body = resp.data;
    if (body is Map) {
      final code = body['code']?.toString();
      if (code != null && code != '200') {
        throw Exception(body['message']?.toString() ?? '请求失败 ($code)');
      }
      if (body.containsKey('data')) return body['data'];
    }
    return body;
  }
}
