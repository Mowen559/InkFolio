import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../auth/cloud_auth_service.dart';

class NotificationInboxItem {
  final int id;
  final String category;
  final String title;
  final String body;
  final String? actionJson;
  final String? actorUsername;
  final String? readAt;
  final String? createdAt;

  const NotificationInboxItem({
    required this.id,
    required this.category,
    required this.title,
    required this.body,
    this.actionJson,
    this.actorUsername,
    this.readAt,
    this.createdAt,
  });

  bool get isUnread => readAt == null || readAt!.trim().isEmpty;

  NotificationInboxItem copyWith({String? readAt}) => NotificationInboxItem(
        id: id,
        category: category,
        title: title,
        body: body,
        actionJson: actionJson,
        actorUsername: actorUsername,
        readAt: readAt ?? this.readAt,
        createdAt: createdAt,
      );

  static String? _parseActorUsername(String? rawJson) {
    if (rawJson == null || rawJson.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map) {
        final name = decoded['actorUsername']?.toString().trim();
        return (name != null && name.isNotEmpty) ? name : null;
      }
    } catch (_) {}
    return null;
  }

  factory NotificationInboxItem.fromJson(Map<String, dynamic> json) {
    final actionJson = json['actionJson']?.toString();
    return NotificationInboxItem(
      id: int.tryParse('${json['id'] ?? 0}') ?? 0,
      category: json['category']?.toString() ?? 'ANNOUNCEMENT',
      title: json['title']?.toString() ?? '',
      body: json['body']?.toString() ?? '',
      actionJson: actionJson,
      actorUsername: _parseActorUsername(actionJson),
      readAt: json['readAt']?.toString(),
      createdAt: json['createdAt']?.toString(),
    );
  }
}

class NotificationPrefItem {
  final String category;
  final String channelType;
  final bool enabled;
  final bool locked;

  const NotificationPrefItem({
    required this.category,
    required this.channelType,
    required this.enabled,
    required this.locked,
  });

  factory NotificationPrefItem.fromJson(Map<String, dynamic> json) => NotificationPrefItem(
        category: json['category']?.toString() ?? '',
        channelType: json['channelType']?.toString() ?? '',
        enabled: json['enabled'] == true,
        locked: json['locked'] == true,
      );
}

class NotificationInboxPage {
  final List<NotificationInboxItem> items;
  final int? nextCursor;
  final bool hasMore;

  const NotificationInboxPage({required this.items, this.nextCursor, this.hasMore = false});
}

/// 统一站内信通知与通道偏好客户端服务（对接 `/api/v1/notifications/*`）
class NotificationInboxService extends ChangeNotifier {
  NotificationInboxService._();
  static final NotificationInboxService instance = NotificationInboxService._();

  int _unreadCount = 0;
  int get unreadCount => _unreadCount;

  void reset() {
    if (_unreadCount == 0) return;
    _unreadCount = 0;
    notifyListeners();
  }

  @visibleForTesting
  void setUnreadCountForTesting(int count) {
    _unreadCount = count;
    notifyListeners();
  }

  dynamic _unwrap(dynamic resp) {
    if (resp == null) return null;
    final body = resp.data;
    if (body is! Map) return body;
    final code = '${body['code'] ?? '200'}';
    if (code != '200' && code != '0' && code != 'OK') {
      throw Exception((body['message'] ?? body['msg'] ?? '请求失败').toString());
    }
    return body['data'];
  }

  Future<int> fetchBadge() async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) {
      reset();
      return 0;
    }
    final resp = await auth.executeAuthorizedRequest('GET', '/api/v1/notifications/badge');
    final data = _unwrap(resp);
    final count = (data is Map) ? (int.tryParse('${data['unreadCount'] ?? 0}') ?? 0) : 0;
    if (count != _unreadCount) {
      _unreadCount = count;
      notifyListeners();
    }
    return _unreadCount;
  }

  Future<NotificationInboxPage> fetchInbox({int? cursorId, int size = 20}) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) return const NotificationInboxPage(items: []);
    final path = Uri(
      path: '/api/v1/notifications',
      queryParameters: {
        'size': '$size',
        if (cursorId != null) 'cursorId': '$cursorId',
      },
    ).toString();
    final resp = await auth.executeAuthorizedRequest('GET', path);
    final data = _unwrap(resp);
    if (data is! Map) return const NotificationInboxPage(items: []);
    final rawItems = data['items'];
    final items = rawItems is List
        ? rawItems
            .whereType<Map>()
            .map((e) => NotificationInboxItem.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : const <NotificationInboxItem>[];
    final nextCursor = int.tryParse('${data['nextCursor'] ?? ''}');
    return NotificationInboxPage(
      items: items,
      nextCursor: nextCursor,
      hasMore: data['hasMore'] == true,
    );
  }

  Future<void> markRead(int messageId) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) return;
    final resp = await auth.executeAuthorizedRequest('POST', '/api/v1/notifications/$messageId/read');
    _unwrap(resp);
    if (_unreadCount > 0) {
      _unreadCount -= 1;
      notifyListeners();
    }
  }

  Future<void> markAllRead(int cutoffId) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) return;
    final resp = await auth.executeAuthorizedRequest('POST', '/api/v1/notifications/read?cutoffId=$cutoffId');
    _unwrap(resp);
    _unreadCount = 0;
    notifyListeners();
  }

  Future<List<NotificationPrefItem>> fetchPreferences() async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) return const [];
    final resp = await auth.executeAuthorizedRequest('GET', '/api/v1/notifications/preferences');
    final data = _unwrap(resp);
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map((e) => NotificationPrefItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<void> updatePreference({
    required String category,
    required String channelType,
    required bool enabled,
  }) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) return;
    final resp = await auth.executeAuthorizedRequest(
      'PUT',
      '/api/v1/notifications/preferences',
      data: {'category': category, 'channelType': channelType, 'enabled': enabled},
    );
    _unwrap(resp);
  }
}
