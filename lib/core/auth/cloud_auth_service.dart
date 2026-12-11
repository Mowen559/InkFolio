import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../sync/sync_manager.dart';
import '../sync/sync_models.dart';
import 'cloud_auth_email_helper.dart';
import 'cloud_auth_token_helper.dart';
import 'cloud_auth_vault_store.dart';
import 'cloud_auth_webdav_helper.dart';
import 'device_proof_signer.dart';

/// 云端图形验证码载荷
class CloudCaptchaPayload {
  final bool enabled;
  final String? captchaId;
  final Uint8List? imageBytes;
  const CloudCaptchaPayload({required this.enabled, this.captchaId, this.imageBytes});
}

/// 统一云端认证与安全凭据中枢 (CloudAuthService)
class CloudAuthService extends ChangeNotifier {
  static final CloudAuthService instance = CloudAuthService._internal();
  factory CloudAuthService() => instance;
  CloudAuthService._internal();

  Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 8),
    receiveTimeout: const Duration(seconds: 12),
    headers: {'Content-Type': 'application/json'},
  ));

  @visibleForTesting
  set dioForTesting(Dio dio) => _dio = dio;

  @visibleForTesting
  void setSessionForTesting({String token = '', String? refreshToken, String userId = '1', String username = 'test_user', bool loggedIn = true}) {
    _token = token; _refreshToken = refreshToken; _userId = userId; _username = username; _isLoggedIn = loggedIn; _lastError = null;
  }

  static const String defaultCloudServerUrl = String.fromEnvironment(
    'DEEPCLOUD_SERVER_URL',
    defaultValue: 'http://192.144.145.23:8080',
  );
  String _serverBaseUrl = defaultCloudServerUrl;
  String? _token, _refreshToken, _userId, _username, _lastError, _lastWebDavSyncStatus;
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
  Dio get dio => _dio;

  /// 纯本地无阻塞加载持久化会话（首帧前即可执行，SQLite 与原子保险箱双向兜底）
  Future<void> hydrateLocalSession() async {
    _serverBaseUrl = defaultCloudServerUrl;
    final stored = await CloudAuthVaultStore.instance.loadSessionWithFallback(
      getDbVar: AppDatabase.instance.getVar,
      putDbVar: AppDatabase.instance.putVar,
    );
    if (stored.token.isNotEmpty || stored.refresh.isNotEmpty) {
      _token = stored.token.isNotEmpty ? stored.token : null;
      _refreshToken = stored.refresh.isNotEmpty ? stored.refresh : null;
      _username = '用户';
      _isLoggedIn = true;
      if (stored.userInfo.isNotEmpty) {
        try {
          final userMap = jsonDecode(stored.userInfo) as Map<String, dynamic>;
          _userId = userMap['id']?.toString() ?? userMap['userId']?.toString();
          _username = userMap['username']?.toString() ?? '用户';
        } catch (_) {}
      }
      if ((_userId == null || _username == '用户') && _token != null) {
        final id = CloudAuthTokenHelper.extractJwtIdentity(_token!);
        _userId ??= id.userId;
        if (id.username != null && id.username!.isNotEmpty) _username = id.username;
      }
      notifyListeners();
    }
  }

  /// 初始化本地持久化会话（先瞬间恢复本地态，令牌临期再静默刷新）
  Future<void> init() async {
    await hydrateLocalSession();
    final savedToken = _token;
    if (savedToken != null && savedToken.isNotEmpty) {
      if (_refreshToken != null && CloudAuthTokenHelper.isJwtExpiredOrExpiringSoon(savedToken)) {
        await refreshAccessToken();
      } else if (_refreshToken == null &&
          CloudAuthTokenHelper.isJwtExpiredOrExpiringSoon(savedToken, threshold: Duration.zero)) {
        await _clearExpiredSession(errorMessage: '云端登录凭据已过期，请重新登录');
        return;
      }
    } else if (_refreshToken != null && _refreshToken!.isNotEmpty) {
      await refreshAccessToken();
    }
    notifyListeners();
  }

  /// 清理已失效的云端登录凭据（保留本地 WebDAV 配置与设备私钥，仅退出失效会话）
  Future<void> _clearExpiredSession({String? errorMessage}) async {
    debugPrint('[CloudAuthService] 清理已失效云端会话: $errorMessage');
    _token = null;
    _refreshToken = null;
    _userId = null;
    _username = null;
    _isLoggedIn = false;
    _lastError = errorMessage;
    await AppDatabase.instance.putVar('cloud_token', '');
    await AppDatabase.instance.putVar('cloud_refresh_token', '');
    await AppDatabase.instance.putVar('cloud_user_info', '');
    await CloudAuthVaultStore.instance.clearSessionEntries();
    notifyListeners();
  }

  /// 并发合并刷新过期 Access Token（网络异常保留凭据，服务端明确拒绝则清理失效登录态）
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
        clientHeader: _resolveClientHeader(),
      );
      if (res.accessToken.isNotEmpty) {
        _token = res.accessToken;
        _refreshToken = res.refreshToken.isNotEmpty ? res.refreshToken : currentRefresh;
        _isLoggedIn = true;
        _lastError = null;
        await CloudAuthVaultStore.instance.persistSession(
          putDbVar: AppDatabase.instance.putVar,
          token: _token!,
          refresh: _refreshToken!,
        );
        notifyListeners();
        completer.complete(true);
        return true;
      }
      if (res.authRejected) {
        await _clearExpiredSession(errorMessage: res.errorMessage ?? '云端登录会话已失效，请重新登录');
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
    final body = (await _dio.get('$_serverBaseUrl/api/v1/auth/public-key')).data;
    final key = body is Map ? body['data']?.toString() : (body is String ? body : null);
    if (key == null || key.trim().isEmpty) throw Exception('获取云端加密公钥失败');
    return encryptPasswordWithPublicKey(rawPassword, key);
  }

  /// 获取图形验证码（若服务端未启用验证码则返回 enabled=false）
  Future<CloudCaptchaPayload> fetchCaptcha() async {
    final res = await CloudAuthTokenHelper.fetchCaptchaRaw(dio: _dio, serverBaseUrl: _serverBaseUrl);
    return CloudCaptchaPayload(enabled: res.enabled, captchaId: res.captchaId, imageBytes: res.imageBytes);
  }

  static String _resolveClientHeader() => CloudAuthTokenHelper.resolveClientHeader();

  String get currentClientHeader => _resolveClientHeader();

  /// 生成与后端 `DeviceTypeResolver` / `DeviceProofVerifier` 匹配的独立客户端标识与设备上下文
  Future<({String clientHeader, Map<String, dynamic> device})> _resolveDeviceContext() =>
      CloudAuthTokenHelper.resolveDeviceContext();

  @visibleForTesting
  Future<({String clientHeader, Map<String, dynamic> device})> resolveDeviceContextForTesting() =>
      _resolveDeviceContext();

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

  String _extractErrorMessage(Object error, {String fallback = '请求失败，请检查网络或服务地址'}) =>
      CloudAuthEmailHelper.extractErrorMessage(error, serverBaseUrl: _serverBaseUrl, fallback: fallback);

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
          await applyLoginSession(token: token, refresh: refresh, user: user, fallbackUsername: username);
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

  /// 发送邮箱验证码 (purpose: login / register / reset_password / device_replace)
  Future<bool> sendEmailCode({required String email, required String purpose}) async {
    _lastError = null;
    try {
      await CloudAuthEmailHelper.sendEmailCode(
        dio: _dio,
        serverBaseUrl: _serverBaseUrl,
        email: email,
        purpose: purpose,
      );
      return true;
    } catch (e) {
      _lastError = _extractErrorMessage(e, fallback: '发送邮箱验证码失败');
      return false;
    }
  }

  /// 邮箱验证码登录
  Future<bool> loginByEmail({required String email, required String code}) async {
    _lastError = null;
    try {
      final devCtx = await _resolveDeviceContext();
      final data = await CloudAuthEmailHelper.loginByEmail(
        dio: _dio,
        serverBaseUrl: _serverBaseUrl,
        email: email,
        code: code,
        clientHeader: devCtx.clientHeader,
        device: devCtx.device,
      );
      final token = data['accessToken']?.toString() ?? data['token']?.toString() ?? '';
      if (token.isEmpty) {
        _lastError = '登录响应缺少令牌';
        return false;
      }
      final refresh = data['refreshToken']?.toString() ?? '';
      final user = data['user'] is Map ? Map<String, dynamic>.from(data['user'] as Map) : <String, dynamic>{'username': email};
      await applyLoginSession(token: token, refresh: refresh, user: user, fallbackUsername: email);
      return true;
    } catch (e) {
      _lastError = _extractErrorMessage(e, fallback: '邮箱验证码登录失败');
      return false;
    }
  }

  /// 忘记密码：通过邮箱验证码自助重置密码
  Future<bool> resetPasswordByEmail({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    _lastError = null;
    try {
      final encryptedPassword = await _fetchAndEncryptPassword(newPassword);
      await CloudAuthEmailHelper.resetPasswordByEmail(
        dio: _dio,
        serverBaseUrl: _serverBaseUrl,
        email: email,
        code: code,
        encryptedPassword: encryptedPassword,
      );
      return true;
    } catch (e) {
      _lastError = _extractErrorMessage(e, fallback: '重置密码失败');
      return false;
    }
  }

  Future<void> applyLoginSession({
    required String token,
    required String refresh,
    required Map<String, dynamic> user,
    required String fallbackUsername,
  }) async {
    _token = token;
    _refreshToken = refresh.isNotEmpty ? refresh : null;
    _userId = user['id']?.toString() ?? user['userId']?.toString() ?? '1';
    _username = user['username']?.toString() ?? fallbackUsername;
    _isLoggedIn = true;

    await CloudAuthVaultStore.instance.persistSession(
      putDbVar: AppDatabase.instance.putVar,
      token: token,
      refresh: refresh,
      userInfoJson: jsonEncode({'id': _userId, 'username': _username}),
    );

    final pulled = await pullWebDavConfigFromCloud();
    if (!pulled && SyncManager.instance.webDavConfig.url.trim().isNotEmpty) {
      unawaited(pushWebDavConfigToCloud(SyncManager.instance.webDavConfig));
    }
    notifyListeners();
  }

  /// 仅注册新云端账号（支持可选绑定邮箱、验证码与邀请码）
  Future<bool> register({
    required String username,
    required String password,
    String? email,
    String? emailCode,
    String? inviteCode,
  }) async {
    _lastError = null;
    try {
      final encryptedPassword = await _fetchAndEncryptPassword(password);
      final response = await _dio.post(
        '$_serverBaseUrl/api/v1/auth/register',
        data: {
          'username': username,
          'password': encryptedPassword,
          if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
          if (emailCode != null && emailCode.trim().isNotEmpty) 'emailCode': emailCode.trim(),
          if (inviteCode != null && inviteCode.trim().isNotEmpty) 'inviteCode': inviteCode.trim(),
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
    String? inviteCode,
    String? captchaId,
    String? captchaCode,
  }) async {
    final registered = await register(username: username, password: password, inviteCode: inviteCode);
    if (!registered) return false;
    return await login(
      username: username,
      password: password,
      captchaId: captchaId,
      captchaCode: captchaCode,
    );
  }

  /// 统一带 401 自动刷新重试的授权请求入口
  Future<Response<dynamic>?> executeAuthorizedRequest(
    String method, String path, {
    dynamic data, dynamic Function()? dataBuilder, ProgressCallback? onSendProgress, CancelToken? cancelToken, Dio? client,
  }) => CloudAuthTokenHelper.executeAuthorizedRequest(
        dio: client ?? _dio, serverBaseUrl: _serverBaseUrl, method: method, path: path,
        data: data, dataBuilder: dataBuilder, onSendProgress: onSendProgress, cancelToken: cancelToken,
        hasToken: () => _isLoggedIn && _token != null && _token!.isNotEmpty,
        buildHeaders: buildAuthorizedHeaders, refreshAccessToken: refreshAccessToken,
      );

  /// 从云端拉取当前用户已绑定的 WebDAV 凭据 (默认不强制全量拉取数据，按用户自同步策略决定)
  Future<bool> pullWebDavConfigFromCloud({
    bool triggerDataSync = true,
    bool forceFull = false,
  }) async {
    if (!_isLoggedIn || _token == null) return false;
    final res = await CloudAuthWebDavHelper.pull(
      executeRequest: executeAuthorizedRequest,
      triggerDataSync: triggerDataSync,
      forceFull: forceFull,
    );
    _lastWebDavSyncStatus = res.status;
    return res.pulled;
  }

  /// 将当前设备的 WebDAV 凭证安全同步到云端 (以便其他端免密继承)
  Future<bool> pushWebDavConfigToCloud(WebDavConfig config) async {
    if (!_isLoggedIn || _token == null || config.url.trim().isEmpty) return false;
    return CloudAuthWebDavHelper.push(config: config, executeRequest: executeAuthorizedRequest);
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
    await CloudAuthVaultStore.instance.clearSessionEntries();
    await SyncManager.instance.clearLocalWebDavConfig();
    notifyListeners();
  }
}
