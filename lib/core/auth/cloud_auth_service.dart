import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../market/user_rule_repo_bootstrap_service.dart';
import '../sync/sync_manager.dart';
import '../sync/sync_models.dart';
import 'cloud_auth_email_helper.dart';
import 'cloud_auth_profile_helper.dart';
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
  void setSessionForTesting({
    String token = '',
    String? refreshToken,
    String userId = '1',
    String username = 'test_user',
    bool loggedIn = true,
    bool? hasLoggedInOnce,
    bool? offlineGuestMode,
    bool sessionHydrated = true,
    bool notify = false,
  }) {
    _token = token; _refreshToken = refreshToken; _userId = userId; _username = username;
    _isLoggedIn = loggedIn; _hasLoggedInOnce = hasLoggedInOnce ?? loggedIn;
    _isOfflineGuestMode = offlineGuestMode ?? false;
    _isSessionHydrated = sessionHydrated;
    _lastError = null;
    if (notify) notifyListeners();
  }

  static const String defaultCloudServerUrl = String.fromEnvironment(
    'DEEPCLOUD_SERVER_URL',
    defaultValue: 'http://192.144.145.23:8080',
  );
  String _serverBaseUrl = defaultCloudServerUrl;
  String? _token, _refreshToken, _userId, _username, _pendingEmailBindTicket, _lastError, _lastWebDavSyncStatus;
  CloudUserProfile _profile = const CloudUserProfile();
  bool _isLoggedIn = false, _hasLoggedInOnce = false, _isOfflineGuestMode = false, _isSessionHydrated = false;
  Completer<bool>? _refreshCompleter;

  bool get isLoggedIn => _isLoggedIn;
  bool get hasLoggedInOnce => _hasLoggedInOnce;
  bool get isOfflineGuestMode => _isOfflineGuestMode;
  bool get isOfflineOnlyMode => !_isLoggedIn && _isOfflineGuestMode;
  bool get isSessionHydrated => _isSessionHydrated;
  bool get canBypassLoginGate => _isLoggedIn || _hasLoggedInOnce || _isOfflineGuestMode;
  String? get token => _token;
  String? get refreshToken => _refreshToken;
  String? get userId => _userId;
  String? get username => _username;
  String? get email => _profile.email;
  String? get avatar => _profile.avatar;
  String? get gender => _profile.gender;
  int? get age => _profile.age;
  String? get qq => _profile.qq;
  String? get bio => _profile.bio;
  CloudUserProfile get profile => _profile;
  String? get pendingEmailBindTicket => _pendingEmailBindTicket;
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
    _hasLoggedInOnce = stored.everLoggedIn;
    _isOfflineGuestMode = stored.offlineGuestMode;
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
          _profile = CloudUserProfile.fromJson(userMap);
        } catch (_) {}
      }
      if ((_userId == null || _username == '用户') && _token != null) {
        final id = CloudAuthTokenHelper.extractJwtIdentity(_token!);
        _userId ??= id.userId;
        if (id.username != null && id.username!.isNotEmpty) _username = id.username;
      }
    }
    _isSessionHydrated = true;
    notifyListeners();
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

  Future<void> _clearExpiredSession({String? errorMessage}) async {
    debugPrint('[CloudAuthService] 清理已失效云端会话: $errorMessage');
    _token = null; _refreshToken = null; _userId = null; _username = null;
    _isLoggedIn = false; _lastError = errorMessage;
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
        dio: _dio, serverBaseUrl: _serverBaseUrl, refreshToken: currentRefresh,
        currentAccessToken: _token, clientHeader: _resolveClientHeader(),
      );
      if (res.accessToken.isNotEmpty) {
        _token = res.accessToken; _isLoggedIn = true; _lastError = null;
        _refreshToken = res.refreshToken.isNotEmpty ? res.refreshToken : currentRefresh;
        await CloudAuthVaultStore.instance.persistSession(
          putDbVar: AppDatabase.instance.putVar, token: _token!, refresh: _refreshToken!);
        notifyListeners(); completer.complete(true); return true;
      }
      if (res.authRejected) await _clearExpiredSession(errorMessage: res.errorMessage ?? '云端登录会话已失效，请重新登录');
      completer.complete(false); return false;
    } catch (e) {
      debugPrint('[CloudAuthService] 自动刷新令牌跳过: $e');
      completer.complete(false); return false;
    } finally {
      _refreshCompleter = null;
    }
  }

  /// 设置云端服务器基地址 (移动端已强制锁定官方节点，禁止自定义篡改)
  Future<void> setServerBaseUrl(String url) async {
    _serverBaseUrl = defaultCloudServerUrl;
    notifyListeners();
  }

  @visibleForTesting
  String encryptPasswordWithPublicKey(String rawPassword, String publicKeyOrPem) =>
      CloudAuthTokenHelper.encryptPasswordWithPublicKey(rawPassword, publicKeyOrPem);

  Future<String> _fetchAndEncryptPassword(String rawPassword) => CloudAuthTokenHelper.fetchAndEncryptPassword(
        dio: _dio,
        serverBaseUrl: _serverBaseUrl,
        rawPassword: rawPassword,
      );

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

  Future<bool> login({
    required String username, required String password, String? captchaId, String? captchaCode,
  }) async {
    _lastError = null; _pendingEmailBindTicket = null;
    try {
      final encryptedPassword = await _fetchAndEncryptPassword(password); final devCtx = await _resolveDeviceContext();
      final response = await _dio.post(
        '$_serverBaseUrl/api/v1/auth/login',
        data: {
          'username': username, 'password': encryptedPassword,
          if (captchaId != null && captchaId.isNotEmpty) 'captchaId': captchaId,
          if (captchaCode != null && captchaCode.isNotEmpty) 'captchaCode': captchaCode, 'device': devCtx.device,
        },
        options: Options(headers: {'X-DeepCloud-Client': devCtx.clientHeader}),
      );
      final respData = response.data;
      if (_isResultSuccess(respData)) {
        final data = (respData['data'] is Map) ? Map<String, dynamic>.from(respData['data'] as Map) : Map<String, dynamic>.from(respData as Map);
        if (data['requiresEmailBind'] == true && (data['emailBindTicket']?.toString().isNotEmpty ?? false)) {
          _pendingEmailBindTicket = data['emailBindTicket'].toString(); _lastError = '当前账号尚未绑定安全邮箱，请先完成引导绑定'; return false;
        }
        final token = data['accessToken']?.toString() ?? data['token']?.toString() ?? '';
        final user = data['user'] is Map ? Map<String, dynamic>.from(data['user'] as Map) : <String, dynamic>{'username': username};
        if (token.isNotEmpty) {
          await applyLoginSession(token: token, refresh: data['refreshToken']?.toString() ?? '', user: user, fallbackUsername: username);
          return true;
        }
      }
      _lastError = respData is Map ? ((respData['message'] ?? respData['msg'])?.toString() ?? '登录失败') : '登录失败，请核对账号与密码';
      return false;
    } catch (e) { _lastError = _extractErrorMessage(e, fallback: '登录失败，请核对云端账号与密码'); return false; }
  }

  Future<bool> sendEmailCode({required String email, required String purpose}) async {
    _lastError = null;
    try {
      await CloudAuthEmailHelper.sendEmailCode(dio: _dio, serverBaseUrl: _serverBaseUrl, email: email, purpose: purpose);
      return true;
    } catch (e) { _lastError = _extractErrorMessage(e, fallback: '发送邮箱验证码失败'); return false; }
  }

  Future<bool> loginByEmail({required String email, required String code}) async {
    _lastError = null;
    try {
      final devCtx = await _resolveDeviceContext();
      final data = await CloudAuthEmailHelper.loginByEmail(
        dio: _dio, serverBaseUrl: _serverBaseUrl, email: email, code: code, clientHeader: devCtx.clientHeader, device: devCtx.device);
      final token = data['accessToken']?.toString() ?? data['token']?.toString() ?? '';
      if (token.isEmpty) { _lastError = '登录响应缺少令牌'; return false; }
      final user = data['user'] is Map ? Map<String, dynamic>.from(data['user'] as Map) : <String, dynamic>{'username': email};
      await applyLoginSession(token: token, refresh: data['refreshToken']?.toString() ?? '', user: user, fallbackUsername: email);
      return true;
    } catch (e) { _lastError = _extractErrorMessage(e, fallback: '邮箱验证码登录失败'); return false; }
  }

  Future<bool> resetPasswordByEmail({required String email, required String code, required String newPassword}) async {
    _lastError = null;
    try {
      final encryptedPassword = await _fetchAndEncryptPassword(newPassword);
      await CloudAuthEmailHelper.resetPasswordByEmail(
        dio: _dio, serverBaseUrl: _serverBaseUrl, email: email, code: code, encryptedPassword: encryptedPassword);
      return true;
    } catch (e) { _lastError = _extractErrorMessage(e, fallback: '重置密码失败'); return false; }
  }

  Future<bool> completeGuidedEmailBind({required String bindTicket, required String email, required String code}) async {
    _lastError = null;
    try {
      final data = await CloudAuthEmailHelper.completeGuidedEmailBind(
        dio: _dio, serverBaseUrl: _serverBaseUrl, bindTicket: bindTicket, email: email, code: code);
      final token = data['accessToken']?.toString() ?? '';
      if (token.isEmpty) { _lastError = '绑定响应缺少令牌'; return false; }
      _pendingEmailBindTicket = null;
      await applyLoginSession(
        token: token, refresh: data['refreshToken']?.toString() ?? '',
        user: {'id': _userId, 'username': _username ?? email, 'email': email.trim()}, fallbackUsername: email);
      return true;
    } catch (e) { _lastError = _extractErrorMessage(e, fallback: '引导绑定邮箱失败'); return false; }
  }

  Future<void> _commitProfile(CloudUserProfile next, {String? nextUsername}) async {
    if (nextUsername != null && nextUsername.isNotEmpty) _username = nextUsername;
    _profile = next;
    await AppDatabase.instance.putVar('cloud_user_info', jsonEncode(_profile.toStorageMap(id: _userId, username: _username)));
    notifyListeners();
  }

  Future<bool> bindAccountEmail({required String email, required String code}) async {
    final res = await CloudAuthEmailHelper.bindAccountEmail(
      executeRequest: executeAuthorizedRequest, serverBaseUrl: _serverBaseUrl, email: email, code: code);
    _lastError = res.error;
    if (!res.ok) return false;
    await _commitProfile(_profile.copyWithEmail(email.trim().toLowerCase()));
    return true;
  }

  Future<bool> updateUserProfile({
    required String username, String? avatar, String? gender, int? age, String? qq, String? bio,
  }) async {
    final res = await CloudAuthProfileHelper.updateProfile(
      executeRequest: executeAuthorizedRequest, serverBaseUrl: _serverBaseUrl,
      username: username, avatar: avatar, gender: gender, age: age, qq: qq, bio: bio);
    _lastError = res.error;
    if (!res.ok) return false;
    await _commitProfile(res.profile ?? _profile, nextUsername: res.username);
    return true;
  }

  Future<void> refreshUserEmail() => refreshUserProfile();

  Future<void> refreshUserProfile() async {
    if (!_isLoggedIn || _token == null) return;
    try {
      final fetched = await CloudAuthProfileHelper.fetchProfile(executeRequest: executeAuthorizedRequest);
      if (fetched != null) await _commitProfile(fetched.profile, nextUsername: fetched.username);
    } catch (_) {}
  }

  Future<void> applyLoginSession({
    required String token, required String refresh, required Map<String, dynamic> user, required String fallbackUsername,
  }) async {
    _token = token; _refreshToken = refresh.isNotEmpty ? refresh : null;
    _userId = user['id']?.toString() ?? user['userId']?.toString() ?? '1';
    _username = user['username']?.toString() ?? fallbackUsername; _profile = _profile.mergeFromUser(user);
    _isLoggedIn = true; _hasLoggedInOnce = true; _isOfflineGuestMode = false; _isSessionHydrated = true;
    final switched = await AppDatabase.instance.switchDatabaseForUser(_userId, openIfClosed: AppDatabase.isInitialized);
    await CloudAuthVaultStore.instance.persistSession(
      putDbVar: AppDatabase.instance.putVar, token: token, refresh: refresh,
      userInfoJson: jsonEncode(_profile.toStorageMap(id: _userId, username: _username)),
    );
    unawaited(refreshUserProfile());
    final emptyRules = switched && AppDatabase.isInitialized && (await AppDatabase.instance.getAllRuleMetadata()).isEmpty;
    final pulled = await pullWebDavConfigFromCloud(triggerDataSync: true, forceFull: emptyRules);
    if (!pulled && SyncManager.instance.webDavConfig.url.trim().isNotEmpty) unawaited(pushWebDavConfigToCloud(SyncManager.instance.webDavConfig));
    unawaited(SyncManager.instance.syncCloudAccount());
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
    dynamic data, dynamic Function()? dataBuilder, Map<String, String>? extraHeaders, ProgressCallback? onSendProgress, CancelToken? cancelToken, Dio? client,
  }) => CloudAuthTokenHelper.executeAuthorizedRequest(
        dio: client ?? _dio, serverBaseUrl: _serverBaseUrl, method: method, path: path,
        data: data, dataBuilder: dataBuilder, extraHeaders: extraHeaders, onSendProgress: onSendProgress, cancelToken: cancelToken,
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

  /// 显式进入持久化离线模式（记住用户选择，冷启动不再重复弹窗拦截）
  Future<void> enterOfflineGuestMode() async {
    _isOfflineGuestMode = true;
    _isSessionHydrated = true;
    _lastError = null;
    notifyListeners();
    try {
      await AppDatabase.instance.putVar('cloud_offline_mode', '1');
    } catch (_) {}
    await CloudAuthVaultStore.instance.writeEntries({'cloud_offline_mode': '1'});
    await UserRuleRepoBootstrapService.clearCloudBoundRepoBindings();
  }

  /// 退出云端登录 (同步清除本机登录态、一次登录与离线标志，保留本地脱机规则与足迹)
  Future<void> logout() async {
    _token = null; _refreshToken = null; _userId = null; _username = null; _profile = const CloudUserProfile(); _pendingEmailBindTicket = null; _lastError = null;
    _isLoggedIn = false; _hasLoggedInOnce = false; _isOfflineGuestMode = false;
    await AppDatabase.instance.putVar('cloud_token', '');
    await AppDatabase.instance.putVar('cloud_refresh_token', '');
    await AppDatabase.instance.putVar('cloud_user_info', '');
    await AppDatabase.instance.putVar('cloud_ever_logged_in', '');
    await AppDatabase.instance.putVar('cloud_offline_mode', '');
    await UserRuleRepoBootstrapService.clearCloudBoundRepoBindings();
    await CloudAuthVaultStore.instance.clearSessionEntries();
    await AppDatabase.instance.switchDatabaseForUser(null, openIfClosed: false);
    await SyncManager.instance.clearLocalWebDavConfig();
    notifyListeners();
  }
}
