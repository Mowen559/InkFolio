import 'package:dio/dio.dart';

/// 用户个人资料轻量模型（自由用户名 + 非必填头像链接/性别/年龄/QQ/个人简介）
class CloudUserProfile {
  final String? email;
  final String? avatar;
  final String? gender;
  final int? age;
  final String? qq;
  final String? bio;

  const CloudUserProfile({this.email, this.avatar, this.gender, this.age, this.qq, this.bio});

  static final RegExp _httpUrlPattern = RegExp(r'^https?://\S+$', caseSensitive: false);

  static bool isSafeAvatarUrl(String? raw) =>
      raw != null && raw.trim().isNotEmpty && raw.trim().length <= 512 && _httpUrlPattern.hasMatch(raw.trim());

  factory CloudUserProfile.fromJson(Map<dynamic, dynamic> json) {
    String? str(String key) {
      final v = json[key]?.toString().trim();
      return (v == null || v.isEmpty) ? null : v;
    }

    int? parseInt(dynamic raw) {
      if (raw == null) return null;
      if (raw is num) return raw.toInt();
      return int.tryParse(raw.toString().trim());
    }

    return CloudUserProfile(
      email: str('email'),
      avatar: str('avatar'),
      gender: str('gender'),
      age: parseInt(json['age']),
      qq: str('qq'),
      bio: str('bio'),
    );
  }

  Map<String, dynamic> toStorageMap({String? id, String? username}) => {
        if (id != null) 'id': id,
        if (username != null) 'username': username,
        if (email != null) 'email': email,
        if (avatar != null) 'avatar': avatar,
        if (gender != null) 'gender': gender,
        if (age != null) 'age': age,
        if (qq != null) 'qq': qq,
        if (bio != null) 'bio': bio,
      };

  CloudUserProfile copyWithEmail(String nextEmail) =>
      CloudUserProfile(email: nextEmail, avatar: avatar, gender: gender, age: age, qq: qq, bio: bio);

  CloudUserProfile mergeFromUser(Map<dynamic, dynamic> user) {
    final inc = CloudUserProfile.fromJson(user);
    return CloudUserProfile(
      email: inc.email ?? email,
      avatar: inc.avatar ?? avatar,
      gender: inc.gender ?? gender,
      age: inc.age ?? age,
      qq: inc.qq ?? qq,
      bio: inc.bio ?? bio,
    );
  }
}

class CloudAuthProfileHelper {
  const CloudAuthProfileHelper._();

  static Future<({String? username, CloudUserProfile profile})?> fetchProfile({
    required Future<Response<dynamic>?> Function(String method, String path, {dynamic data}) executeRequest,
  }) async {
    final res = await executeRequest('GET', '/api/v1/auth/userinfo');
    final raw = res?.data;
    final data = (raw is Map && raw['data'] is Map) ? raw['data'] as Map : (raw is Map ? raw : null);
    if (data == null) return null;
    final uname = data['username']?.toString().trim();
    return (
      username: (uname == null || uname.isEmpty) ? null : uname,
      profile: CloudUserProfile.fromJson(data),
    );
  }

  static Future<({bool ok, String? username, CloudUserProfile? profile, String? error})> updateProfile({
    required Future<Response<dynamic>?> Function(String method, String path, {dynamic data}) executeRequest,
    required String serverBaseUrl,
    required String username,
    String? avatar,
    String? gender,
    int? age,
    String? qq,
    String? bio,
  }) async {
    try {
      final payload = <String, dynamic>{
        'username': username.trim(),
        'avatar': avatar?.trim() ?? '',
        'gender': gender?.trim() ?? '',
        'age': age,
        'qq': qq?.trim() ?? '',
        'bio': bio?.trim() ?? '',
      };
      final res = await executeRequest('PUT', '/api/v1/user/profile', data: payload);
      if (res == null) return (ok: false, username: null, profile: null, error: '请求失败，请检查登录状态');
      final raw = res.data;
      if (raw is Map) {
        final code = raw['code'];
        if (code != null && code != 200 && code != '200') {
          final msg = (raw['message'] ?? raw['msg'])?.toString().trim();
          return (ok: false, username: null, profile: null, error: (msg != null && msg.isNotEmpty) ? msg : '保存资料失败');
        }
        final data = raw['data'] is Map ? raw['data'] as Map : raw;
        return (
          ok: true,
          username: data['username']?.toString().trim() ?? username.trim(),
          profile: CloudUserProfile.fromJson(data),
          error: null,
        );
      }
      return (ok: true, username: username.trim(), profile: null, error: null);
    } catch (e) {
      return (ok: false, username: null, profile: null, error: e.toString().replaceFirst('Exception: ', '').trim());
    }
  }
}
