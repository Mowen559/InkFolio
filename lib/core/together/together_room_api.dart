import 'dart:convert';
import 'package:dio/dio.dart';
import 'together_models.dart';

typedef TogetherAuthSnapshot = ({
  String baseUrl,
  String token,
  String userId,
  String nickname,
  String avatar,
  bool isLoggedIn,
});

/// 无状态 REST 通信适配器：统一解包 Result<T> 与 DPoP 设备证明鉴权请求头
class TogetherRoomApiClient {
  final Dio Function() _dioProvider;
  final TogetherAuthSnapshot Function() _authProvider;
  final Future<Map<String, String>> Function(String method, String path)? _headersProvider;

  const TogetherRoomApiClient({
    required Dio Function() dioProvider,
    required TogetherAuthSnapshot Function() authProvider,
    Future<Map<String, String>> Function(String method, String path)? headersProvider,
  })  : _dioProvider = dioProvider,
        _authProvider = authProvider,
        _headersProvider = headersProvider;

  Future<Options> _options(String method, String path) async {
    if (_headersProvider != null) {
      final headers = await _headersProvider!(method, path);
      if (headers.isNotEmpty) return Options(headers: headers);
    }
    final token = _authProvider().token;
    return Options(headers: {if (token.isNotEmpty) 'Authorization': 'Bearer $token'});
  }

  String _url(String path) => '${_authProvider().baseUrl.replaceAll(RegExp(r'/+$'), '')}$path';

  static dynamic unwrapResult(dynamic body) {
    if (body is String) {
      final trimmed = body.trim();
      if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
        try {
          body = jsonDecode(trimmed);
        } catch (_) {}
      }
    }
    if (body is Map && body.containsKey('code') &&
        (body.containsKey('data') || body.containsKey('message'))) {
      final code = body['code']?.toString() ?? '';
      if (code.isNotEmpty && code != '200' && code != '0') {
        throw StateError(body['message']?.toString() ?? '请求失败 ($code)');
      }
      return body['data'];
    }
    return body;
  }

  Future<List<TogetherRoomInfo>> listRooms() async {
    const path = '/api/music/room/list';
    final res = await _dioProvider().get(_url(path), options: await _options('GET', path));
    final raw = unwrapResult(res.data);
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => TogetherRoomInfo.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<TogetherRoomInfo?> createRoom(Map<String, dynamic> body) async {
    const path = '/api/music/room/create';
    final res = await _dioProvider().post(_url(path), data: body, options: await _options('POST', path));
    final data = unwrapResult(res.data);
    return data is Map ? TogetherRoomInfo.fromJson(Map<String, dynamic>.from(data)) : null;
  }

  Future<TogetherRoomInfo?> joinRoom(Map<String, dynamic> body) async {
    const path = '/api/music/room/join';
    final res = await _dioProvider().post(_url(path), data: body, options: await _options('POST', path));
    final data = unwrapResult(res.data);
    return data is Map ? TogetherRoomInfo.fromJson(Map<String, dynamic>.from(data)) : null;
  }

  Future<TogetherRoomInfo?> joinByInvite(Map<String, dynamic> body) async {
    const path = '/api/music/room/join-by-invite';
    final res = await _dioProvider().post(_url(path), data: body, options: await _options('POST', path));
    final data = unwrapResult(res.data);
    return data is Map ? TogetherRoomInfo.fromJson(Map<String, dynamic>.from(data)) : null;
  }

  Future<String?> createInviteCode(String roomId) async {
    final path = '/api/music/room/$roomId/invite';
    final res = await _dioProvider().post(_url(path), options: await _options('POST', path));
    final data = unwrapResult(res.data);
    return data is Map ? (data['code'] ?? data['inviteCode'])?.toString() : null;
  }

  Future<void> postAction(String path, Map<String, dynamic> body) async {
    await _dioProvider().post(_url(path), data: body, options: await _options('POST', path));
  }

  Future<Map<String, dynamic>?> fetchRoomState(String roomId) async {
    final path = '/api/music/room/$roomId/state';
    final res = await _dioProvider().get(_url(path), options: await _options('GET', path));
    final data = unwrapResult(res.data);
    return data is Map ? Map<String, dynamic>.from(data) : null;
  }

  Future<List<TogetherRoomShareItem>> listRoomShares() async {
    const path = '/api/music/room/shares';
    final res = await _dioProvider().get(_url(path), options: await _options('GET', path));
    final raw = unwrapResult(res.data);
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => TogetherRoomShareItem.fromJson(Map<String, dynamic>.from(e)))
        .where((e) => e.inviteToken.isNotEmpty)
        .toList();
  }

  Future<TogetherRoomShareItem?> publishRoomShare(Map<String, dynamic> body) async {
    const path = '/api/music/room/shares';
    final res = await _dioProvider().post(_url(path), data: body, options: await _options('POST', path));
    final data = unwrapResult(res.data);
    return data is Map ? TogetherRoomShareItem.fromJson(Map<String, dynamic>.from(data)) : null;
  }

  Future<void> deleteRoomShare(String shareId, {String? userId}) async {
    final path = '/api/music/room/shares/$shareId';
    await _dioProvider().delete(
      _url(path),
      queryParameters: {if (userId != null && userId.isNotEmpty) 'userId': userId},
      options: await _options('DELETE', path),
    );
  }
}
