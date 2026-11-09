import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../sync/sync_manager.dart';
import '../sync/sync_models.dart';

/// 统一云端认证与安全凭据中枢 (CloudAuthService)
/// 负责云端登录鉴权、Token 自动续期，以及 WebDAV 凭据的跨端自动分发装配
class CloudAuthService extends ChangeNotifier {
  static final CloudAuthService instance = CloudAuthService._internal();
  factory CloudAuthService() => instance;
  CloudAuthService._internal();

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      headers: {
        'Content-Type': 'application/json',
      },
    ),
  );

  String _serverBaseUrl = 'http://127.0.0.1:8080';
  String? _token;
  String? _userId;
  String? _username;
  bool _isLoggedIn = false;

  bool get isLoggedIn => _isLoggedIn;
  String? get token => _token;
  String? get userId => _userId;
  String? get username => _username;
  String get serverBaseUrl => _serverBaseUrl;

  /// 初始化本地持久化会话
  Future<void> init() async {
    final savedUrl = await AppDatabase.instance.getVar('cloud_server_url');
    if (savedUrl != null && savedUrl.trim().isNotEmpty) {
      _serverBaseUrl = savedUrl.trim();
    }

    final savedToken = await AppDatabase.instance.getVar('cloud_token');
    final savedUserInfo = await AppDatabase.instance.getVar('cloud_user_info');

    if (savedToken != null && savedToken.isNotEmpty) {
      _token = savedToken;
      if (savedUserInfo != null) {
        try {
          final userMap = jsonDecode(savedUserInfo) as Map<String, dynamic>;
          _userId = userMap['id']?.toString() ?? userMap['userId']?.toString();
          _username = userMap['username']?.toString() ?? '用户';
          _isLoggedIn = true;
        } catch (_) {}
      }
    }
    notifyListeners();
  }

  /// 设置云端服务器基地址
  Future<void> setServerBaseUrl(String url) async {
    var cleanUrl = url.trim();
    if (cleanUrl.endsWith('/')) {
      cleanUrl = cleanUrl.substring(0, cleanUrl.length - 1);
    }
    _serverBaseUrl = cleanUrl;
    await AppDatabase.instance.putVar('cloud_server_url', cleanUrl);
    notifyListeners();
  }

  /// 云端账号密码登录
  Future<bool> login({
    required String username,
    required String password,
  }) async {
    try {
      final response = await _dio.post(
        '$_serverBaseUrl/api/v1/auth/login',
        data: {
          'username': username,
          'password': password,
        },
      );

      final respData = response.data;
      if (respData is Map &&
          (respData['code'] == 200 || respData['code'] == '200')) {
        final data = respData['data'] as Map<String, dynamic>? ?? {};
        final token = data['accessToken']?.toString() ??
            data['token']?.toString() ??
            '';
        final user = data['user'] as Map<String, dynamic>? ?? {};

        if (token.isNotEmpty) {
          _token = token;
          _userId = user['id']?.toString() ?? user['userId']?.toString() ?? '1';
          _username = user['username']?.toString() ?? username;
          _isLoggedIn = true;

          // 持久化到本地 SQLite
          await AppDatabase.instance.putVar('cloud_token', token);
          await AppDatabase.instance.putVar('cloud_user_info', jsonEncode(user));

          // 核心联动：登录成功后，立即尝试从云端拉取已绑定的 WebDAV 凭据
          await pullWebDavConfigFromCloud();

          notifyListeners();
          return true;
        }
      }
      return false;
    } catch (e) {
      debugPrint('[CloudAuthService] 登录请求异常: $e');
      return false;
    }
  }

  /// 从云端拉取当前用户已绑定的 WebDAV 凭据 (免去在手机/电视上手动输入的麻烦)
  Future<bool> pullWebDavConfigFromCloud() async {
    if (!_isLoggedIn || _token == null) return false;

    try {
      final response = await _dio.get(
        '$_serverBaseUrl/api/v1/system/configs/webdav',
        options: Options(
          headers: {'Authorization': 'Bearer $_token'},
        ),
      );

      if (response.data is Map &&
          (response.data['code'] == 200 || response.data['code'] == '200')) {
        final configData = response.data['data'] as Map<String, dynamic>?;
        if (configData != null && configData.isNotEmpty) {
          final webDavConfig = WebDavConfig.fromMap(configData);
          if (webDavConfig.url.isNotEmpty) {
            // 自动配置到本地 SyncManager
            await SyncManager.instance.saveWebDavConfig(webDavConfig);
            debugPrint('[CloudAuthService] 成功从云端装配 WebDAV 凭据: ${webDavConfig.url}');
            return true;
          }
        }
      }
    } catch (e) {
      debugPrint('[CloudAuthService] 从云端拉取 WebDAV 凭据遇到降级: $e');
    }
    return false;
  }

  /// 将当前设备的 WebDAV 凭证安全同步到云端 (以便其他端免密继承)
  Future<bool> pushWebDavConfigToCloud(WebDavConfig config) async {
    if (!_isLoggedIn || _token == null) return false;

    try {
      final response = await _dio.post(
        '$_serverBaseUrl/api/v1/system/configs/webdav',
        data: config.toMap(),
        options: Options(
          headers: {'Authorization': 'Bearer $_token'},
        ),
      );

      return response.data is Map &&
          (response.data['code'] == 200 || response.data['code'] == '200');
    } catch (e) {
      debugPrint('[CloudAuthService] 上报 WebDAV 凭据到云端异常: $e');
      return false;
    }
  }

  /// 退出云端登录 (保持本地脱机媒体与规则不动，保障脱机自治)
  Future<void> logout() async {
    _token = null;
    _userId = null;
    _username = null;
    _isLoggedIn = false;

    await AppDatabase.instance.putVar('cloud_token', '');
    await AppDatabase.instance.putVar('cloud_user_info', '');
    notifyListeners();
  }
}
