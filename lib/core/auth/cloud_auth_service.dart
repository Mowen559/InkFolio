import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../sync/sync_manager.dart';
import '../sync/sync_models.dart';
import 'cloud_auth_token_helper.dart';
import 'device_hardware_id.dart';
import 'device_proof_signer.dart';

/// 云端图形验证码载荷
class CloudCaptchaPayload {
  final bool enabled;
  final String? captchaId;
  final Uint8List? imageBytes;

  const CloudCaptchaPayload({
    required this.enabled,
    this.captchaId,
    this.imageBytes,
  });
}

/// 统一云端认证与安全凭据中枢 (CloudAuthService)
/// 对接后端 iam-service `/api/v1/auth/*`（RSA 公钥加密、可选图形验证码、设备上下文、登录与注册）
class CloudAuthService extends ChangeNotifier {
  static final CloudAuthService instance = CloudAuthService._internal();
  factory CloudAuthService() => instance;
  CloudAuthService._internal();

  Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 12),
      headers: {
        'Content-Type': 'application/json',
      },
    ),
  );

  @visibleForTesting
  set dioForTesting(Dio dio) => _dio = dio;

  static const String defaultCloudServerUrl = 'http://192.144.145.23:8080';
  String _serverBaseUrl = defaultCloudServerUrl;
  String? _token;
  String? _refreshToken;
  String? _userId;
  String? _username;
  String? _lastError;
  String? _lastWebDavSyncStatus;
  bool _isLoggedIn = false;
  Completer<bool>? _refreshCompleter;

  bool get isLoggedIn => _isLoggedIn;
  String? get token => _token;
  String? get refreshToken => _refreshToken;
  String? get userId => _userId;
  String? get username => _username;
  String? get lastError => _lastError;
  String? get lastWebDavSyncStatus => _lastWebDavSyncStatus;
  String get serverBaseUrl => _serverBaseUrl;

  /// 初始化本地持久化会话（并在令牌即将过期时静默刷新）
  Future<void> init() async {
    // 强制收敛锁定官方统一控制面节点，禁止移动端自定义节点漂移
    _serverBaseUrl = defaultCloudServerUrl;

    final savedToken = await AppDatabase.instance.getVar('cloud_token');
    final savedRefresh = await AppDatabase.instance.getVar('cloud_refresh_token');
    final savedUserInfo = await AppDatabase.instance.getVar('cloud_user_info');

    if (savedToken != null && savedToken.isNotEmpty) {
      _token = savedToken;
      _refreshToken = (savedRefresh != null && savedRefresh.isNotEmpty) ? savedRefresh : null;
      _username = '用户';
      _isLoggedIn = true;
      if (savedUserInfo != null && savedUserInfo.isNotEmpty) {
        try {
          final userMap = jsonDecode(savedUserInfo) as Map<String, dynamic>;
          _userId = userMap['id']?.toString() ?? userMap['userId']?.toString();
          _username = userMap['username']?.toString() ?? '用户';
        } catch (_) {}
      }
      if (_refreshToken != null && CloudAuthTokenHelper.isJwtExpiredOrExpiringSoon(savedToken)) {
        await refreshAccessToken();
      }
    }
    notifyListeners();
  }

  /// 并发合并刷新过期 Access Token（网络异常保留既有凭据，不误清登录态）
  Future<bool> refreshAccessToken() async {
    final currentRefresh = _refreshToken;
    if (currentRefresh == null || currentRefresh.isEmpty) return false;
    if (_refreshCompleter != null) return _refreshCompleter!.future;

    final completer = Completer<bool>();
    _refreshCompleter = completer;
    try {
      final res = await CloudAuthTokenHelper.refreshTokens(
        dio: _dio,
        serverBaseUrl: _serverBaseUrl,
        refreshToken: currentRefresh,
        currentAccessToken: _token,
      );
      if (res.accessToken.isNotEmpty) {
        _token = res.accessToken;
        _refreshToken = res.refreshToken.isNotEmpty ? res.refreshToken : currentRefresh;
        _isLoggedIn = true;
        await AppDatabase.instance.putVar('cloud_token', _token!);
        await AppDatabase.instance.putVar('cloud_refresh_token', _refreshToken!);
        notifyListeners();
        completer.complete(true);
        return true;
      }
      completer.complete(false);
      return false;
    } catch (e) {
      debugPrint('[CloudAuthService] 自动刷新令牌跳过: $e');
      completer.complete(false);
      return false;
    } finally {
      _refreshCompleter = null;
    }
  }

  /// 设置云端服务器基地址 (移动端已强制锁定官方节点，禁止自定义篡改)
  Future<void> setServerBaseUrl(String url) async {
    _serverBaseUrl = defaultCloudServerUrl;
    notifyListeners();
  }

  /// 使用服务端 RSA 公钥对密码进行 PKCS1 加密
  @visibleForTesting
  String encryptPasswordWithPublicKey(String rawPassword, String publicKeyOrPem) {
    final trimmed = publicKeyOrPem.trim();
    final pem = trimmed.contains('BEGIN PUBLIC KEY')
        ? trimmed
        : '-----BEGIN PUBLIC KEY-----\n$trimmed\n-----END PUBLIC KEY-----';
    final dynamic parsedKey = enc.RSAKeyParser().parse(pem);
    final encrypter = enc.Encrypter(enc.RSA(publicKey: parsedKey));
    return encrypter.encrypt(rawPassword).base64;
  }

  Future<String> _fetchAndEncryptPassword(String rawPassword) async {
    final resp = await _dio.get('$_serverBaseUrl/api/v1/auth/public-key');
    final body = resp.data;
    String? key;
    if (body is Map) {
      key = body['data']?.toString();
    } else if (body is String) {
      key = body;
    }
    if (key == null || key.trim().isEmpty) {
      throw Exception('获取云端加密公钥失败');
    }
    return encryptPasswordWithPublicKey(rawPassword, key);
  }

  /// 获取图形验证码（若服务端未启用验证码则返回 enabled=false）
  Future<CloudCaptchaPayload> fetchCaptcha() async {
    try {
      final resp = await _dio.get('$_serverBaseUrl/api/v1/auth/captcha');
      final raw = resp.data;
      final Map<String, dynamic> payload = (raw is Map && raw['data'] is Map)
          ? Map<String, dynamic>.from(raw['data'] as Map)
          : (raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{});

      final enabled = payload['enabled'] == true;
      if (!enabled) {
        return const CloudCaptchaPayload(enabled: false);
      }
      final captchaId = payload['captchaId']?.toString();
      final imgStr = payload['captchaImg']?.toString() ?? '';
      Uint8List? bytes;
      if (imgStr.isNotEmpty) {
        final b64 = imgStr.contains(',') ? imgStr.split(',').last : imgStr;
        bytes = base64Decode(b64);
      }
      return CloudCaptchaPayload(
        enabled: true,
        captchaId: captchaId,
        imageBytes: bytes,
      );
    } catch (e) {
      debugPrint('[CloudAuthService] 获取验证码跳过: $e');
      return const CloudCaptchaPayload(enabled: false);
    }
  }

  /// 生成与后端 `DeviceTypeResolver` / `DeviceProofVerifier` 匹配的客户端标识与设备上下文
  Future<({String clientHeader, Map<String, dynamic> device})> _resolveDeviceContext() async {
    final deviceId = await DeviceHardwareIdResolver.resolvePersistentHardwareId();
    final publicKeyBase64 = await DeviceProofSigner.instance.getPublicKeyBase64();

    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    final clientHeader = isDesktop ? 'electron' : 'native-phone';
    final deviceType = isDesktop ? 'PC' : 'PHONE';
    final deviceName = isDesktop ? 'DeepCloud Desktop' : 'DeepCloud Mobile';

    return (
      clientHeader: clientHeader,
      device: {
        'type': deviceType,
        'fingerprint': deviceId,
        'publicKey': publicKeyBase64,
        'name': deviceName,
      },
    );
  }

  /// 生成携带 Authorization + DPoP 设备证明签名的认证请求头（令牌临期时先尝试续期）
  Future<Map<String, String>> buildAuthorizedHeaders(String method, String path) async {
    if (_token != null &&
        _token!.isNotEmpty &&
        _refreshToken != null &&
        CloudAuthTokenHelper.isJwtExpiredOrExpiringSoon(_token!)) {
      await refreshAccessToken();
    }
    final currentToken = _token;
    if (currentToken == null || currentToken.isEmpty) {
      return const {};
    }
    return DeviceProofSigner.instance.buildAuthHeaders(
      method: method,
      path: path,
      accessToken: currentToken,
    );
  }

  String _extractErrorMessage(Object error, {String fallback = '请求失败，请检查网络或服务地址'}) {
    if (error is DioException) {
      final data = error.response?.data;
      if (data is Map) {
        final msg = data['message'] ?? data['msg'] ?? data['error'];
        if (msg != null && msg.toString().trim().isNotEmpty) {
          return msg.toString().trim();
        }
      }
      if (error.type == DioExceptionType.connectionError ||
          error.type == DioExceptionType.connectionTimeout) {
        return '无法连接云端服务 ($_serverBaseUrl)';
      }
      final status = error.response?.statusCode;
      if (status == 404) {
        return '云端认证接口未找到 (HTTP 404)，请检查服务地址 ($_serverBaseUrl) 是否正确';
      }
      if (status != null && status >= 500) {
        return '云端服务异常 (HTTP $status)，请稍后重试';
      }
      if (status != null) {
        return '请求失败 (HTTP $status)';
      }
    }
    final text = error.toString().replaceFirst('Exception: ', '').trim();
    return text.isNotEmpty ? text : fallback;
  }

  bool _isResultSuccess(dynamic respData) {
    if (respData is! Map) return false;
    final code = respData['code'];
    return code == null || code == 200 || code == '200';
  }

  /// 云端账号密码登录（对齐 iam-service RSA + DeviceContext 契约）
  Future<bool> login({
    required String username,
    required String password,
    String? captchaId,
    String? captchaCode,
  }) async {
    _lastError = null;
    try {
      final encryptedPassword = await _fetchAndEncryptPassword(password);
      final devCtx = await _resolveDeviceContext();

      final response = await _dio.post(
        '$_serverBaseUrl/api/v1/auth/login',
        data: {
          'username': username,
          'password': encryptedPassword,
          if (captchaId != null && captchaId.isNotEmpty) 'captchaId': captchaId,
          if (captchaCode != null && captchaCode.isNotEmpty) 'captchaCode': captchaCode,
          'device': devCtx.device,
        },
        options: Options(
          headers: {'X-DeepCloud-Client': devCtx.clientHeader},
        ),
      );

      final respData = response.data;
      if (_isResultSuccess(respData)) {
        final Map<String, dynamic> data = (respData['data'] is Map)
            ? Map<String, dynamic>.from(respData['data'] as Map)
            : Map<String, dynamic>.from(respData as Map);
        final token = data['accessToken']?.toString() ??
            data['token']?.toString() ??
            '';
        final refresh = data['refreshToken']?.toString() ?? '';
        final user = data['user'] is Map
            ? Map<String, dynamic>.from(data['user'] as Map)
            : <String, dynamic>{'username': username};

        if (token.isNotEmpty) {
          _token = token;
          _refreshToken = refresh.isNotEmpty ? refresh : null;
          _userId = user['id']?.toString() ?? user['userId']?.toString() ?? '1';
          _username = user['username']?.toString() ?? username;
          _isLoggedIn = true;

          await AppDatabase.instance.putVar('cloud_token', token);
          await AppDatabase.instance.putVar('cloud_refresh_token', refresh);
          await AppDatabase.instance.putVar(
            'cloud_user_info',
            jsonEncode({'id': _userId, 'username': _username}),
          );

          final pulled = await pullWebDavConfigFromCloud();
          if (!pulled && SyncManager.instance.webDavConfig.url.trim().isNotEmpty) {
            unawaited(pushWebDavConfigToCloud(SyncManager.instance.webDavConfig));
          }
          notifyListeners();
          return true;
        }
      }

      if (respData is Map) {
        _lastError = (respData['message'] ?? respData['msg'])?.toString() ?? '登录失败';
      } else {
        _lastError = '登录失败，请核对账号与密码';
      }
      return false;
    } catch (e) {
      _lastError = _extractErrorMessage(e, fallback: '登录失败，请核对云端账号与密码');
      debugPrint('[CloudAuthService] 登录请求异常: $e');
      return false;
    }
  }

  /// 仅注册新云端账号（不自动登录，注册成功后由用户在登录页输验证码登录）
  Future<bool> register({
    required String username,
    required String password,
  }) async {
    _lastError = null;
    try {
      final encryptedPassword = await _fetchAndEncryptPassword(password);
      final response = await _dio.post(
        '$_serverBaseUrl/api/v1/auth/register',
        data: {
          'username': username,
          'password': encryptedPassword,
        },
      );

      final respData = response.data;
      if (respData is Map && !_isResultSuccess(respData)) {
        _lastError = (respData['message'] ?? respData['msg'])?.toString() ?? '注册失败';
        return false;
      }
      return true;
    } catch (e) {
      _lastError = _extractErrorMessage(e, fallback: '注册失败，请稍后重试');
      debugPrint('[CloudAuthService] 注册请求异常: $e');
      return false;
    }
  }

  /// 注册新云端账号（兼容旧调用：注册成功后自动执行登录）
  Future<bool> registerAndLogin({
    required String username,
    required String password,
    String? captchaId,
    String? captchaCode,
  }) async {
    final registered = await register(username: username, password: password);
    if (!registered) return false;
    return await login(
      username: username,
      password: password,
      captchaId: captchaId,
      captchaCode: captchaCode,
    );
  }

  /// 从云端拉取当前用户已绑定的 WebDAV 凭据 (免去在手机/电视上手动输入的麻烦，并自动拉取它端历史)
  Future<bool> pullWebDavConfigFromCloud() async {
    if (!_isLoggedIn || _token == null) return false;

    const path = '/api/v1/media/sync/webdav';
    try {
      var headers = await buildAuthorizedHeaders('GET', path);
      var response = await _dio.get(
        '$_serverBaseUrl$path',
        options: Options(headers: headers, validateStatus: (_) => true),
      );
      if (response.statusCode == 401 && await refreshAccessToken()) {
        headers = await buildAuthorizedHeaders('GET', path);
        response = await _dio.get(
          '$_serverBaseUrl$path',
          options: Options(headers: headers, validateStatus: (_) => true),
        );
      }

      if (response.data is Map &&
          (response.data['code'] == 200 || response.data['code'] == '200')) {
        final rawData = response.data['data'];
        if (rawData is Map && rawData.isNotEmpty) {
          final webDavConfig = WebDavConfig.fromMap(Map<String, dynamic>.from(rawData));
          if (webDavConfig.url.isNotEmpty) {
            await SyncManager.instance.saveWebDavConfig(webDavConfig, syncToCloud: false);
            unawaited(SyncManager.instance.pullFromWebDav(forceFull: true));
            _lastWebDavSyncStatus = '已自动同步云端 WebDAV 配置并全量合流';
            debugPrint('[CloudAuthService] 成功从云端装配 WebDAV 凭据并触发拉取同步: ${webDavConfig.url}');
            return true;
          }
        }
        _lastWebDavSyncStatus = '云端暂未保存 WebDAV 配置';
      } else if (response.data is Map) {
        _lastWebDavSyncStatus = (response.data['message'] ?? '云端拉取 WebDAV 失败').toString();
      }
    } catch (e) {
      final msg = _extractErrorMessage(e, fallback: '拉取云端 WebDAV 配置失败');
      _lastWebDavSyncStatus = msg.contains('设备证明') ? '设备安全凭证已升级，请重新登录云端通行证' : msg;
      debugPrint('[CloudAuthService] 从云端拉取 WebDAV 凭据遇到降级: $e');
    }
    return false;
  }

  /// 将当前设备的 WebDAV 凭证安全同步到云端 (以便其他端免密继承)
  Future<bool> pushWebDavConfigToCloud(WebDavConfig config) async {
    if (!_isLoggedIn || _token == null || config.url.trim().isEmpty) return false;

    const path = '/api/v1/media/sync/webdav';
    try {
      final payload = Map<String, dynamic>.from(config.toMap());
      payload['updatedAt'] = DateTime.now().millisecondsSinceEpoch;
      final headers = await buildAuthorizedHeaders('POST', path);
      final response = await _dio.post(
        '$_serverBaseUrl$path',
        data: payload,
        options: Options(headers: headers),
      );

      return response.data is Map &&
          (response.data['code'] == 200 || response.data['code'] == '200');
    } catch (e) {
      debugPrint('[CloudAuthService] 上报 WebDAV 凭据到云端异常: $e');
      return false;
    }
  }

  /// 退出云端登录 (同步清除本机登录态与 WebDAV 凭据，保留本地脱机规则与足迹)
  Future<void> logout() async {
    _token = null;
    _refreshToken = null;
    _userId = null;
    _username = null;
    _lastError = null;
    _isLoggedIn = false;

    await AppDatabase.instance.putVar('cloud_token', '');
    await AppDatabase.instance.putVar('cloud_refresh_token', '');
    await AppDatabase.instance.putVar('cloud_user_info', '');
    await SyncManager.instance.clearLocalWebDavConfig();
    notifyListeners();
  }
}
