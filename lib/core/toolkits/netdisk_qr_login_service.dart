import 'dart:convert';
import 'package:dio/dio.dart';

enum NetdiskQrState { waiting, scanned, confirmed, expired, cancelled, error }

class NetdiskQrSession {
  final String provider;
  final String token;
  final String qrText;
  final String qrImageUrl;
  final String reqId;
  final Map<String, dynamic> extra;

  const NetdiskQrSession({
    required this.provider,
    required this.token,
    this.qrText = '',
    this.qrImageUrl = '',
    this.reqId = '',
    this.extra = const {},
  });
}

class NetdiskQrPollResult {
  final NetdiskQrState state;
  final String message;
  final String credential;
  final String accountName;

  const NetdiskQrPollResult({
    required this.state,
    this.message = '',
    this.credential = '',
    this.accountName = '',
  });
}

/// 纯白盒四网盘（夸克 / UC / 百度 / 阿里云盘）官方扫码登录协议客户端
class NetdiskQrLoginService {
  NetdiskQrLoginService._();

  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0.0.0 Safari/537.36';

  static String scanGuideText(String provider) {
    switch (provider) {
      case 'quark':
        return '请使用手机「夸克 App」扫描二维码';
      case 'uc':
        return '请使用手机「UC 浏览器 / UC 网盘 App」扫描二维码';
      case 'baidu':
        return '请使用手机「百度网盘 App」扫描二维码';
      case 'alipan':
        return '请使用手机「阿里云盘 App」扫描二维码';
      default:
        return '请使用对应网盘官方 App 扫描二维码';
    }
  }

  static Future<NetdiskQrSession> createSession(
    String provider, {
    Dio? dio,
    CancelToken? cancelToken,
  }) async {
    final client = dio ?? _defaultDio();
    final reqId = 'dc${DateTime.now().millisecondsSinceEpoch}';
    switch (provider) {
      case 'quark':
        return _createCasQrSession(
          provider: 'quark',
          reqId: reqId,
          apiUrl: 'https://uop.quark.cn/cas/ajax/getTokenForQrcodeLogin',
          clientId: '532',
          qrBuilder: (t) =>
              'https://su.quark.cn/4_eMHBJ?token=$t&client_id=532&ssb=weblogin&uc_param_str=&uc_biz_str=S%3Acustom%7COPT%3ASAREA%400%7COPT%3AIMMERSIVE%401%7COPT%3ABACK_BTN_STYLE%400',
          dio: client,
          cancelToken: cancelToken,
        );
      case 'uc':
        return _createCasQrSession(
          provider: 'uc',
          reqId: reqId,
          apiUrl: 'https://api.open.uc.cn/cas/ajax/getTokenForQrcodeLogin',
          clientId: '381',
          qrBuilder: (t) =>
              'https://su.uc.cn/1_n0Zza?uc_param_str=&token=$t&client_id=381&uc_biz_str=S%3Acustom%7CC%3Atitlebar_fix',
          dio: client,
          cancelToken: cancelToken,
        );
      case 'baidu':
        final resp = await client.get<dynamic>(
          'https://passport.baidu.com/v2/api/getqrcode',
          queryParameters: const {'lp': 'pc', 'tpl': 'netdisk'},
          cancelToken: cancelToken,
          options: Options(headers: {'User-Agent': _ua}),
        );
        final map = decodeJsonOrJsonp(resp.data);
        final sign = '${map['sign'] ?? ''}'.trim();
        final img = '${map['imgurl'] ?? ''}'.trim();
        if (sign.isEmpty || img.isEmpty) {
          throw StateError('获取百度网盘二维码失败');
        }
        return NetdiskQrSession(
          provider: 'baidu',
          token: sign,
          qrImageUrl: img.startsWith('http') ? img : 'https://$img',
          reqId: reqId,
        );
      case 'alipan':
        final resp = await client.get<dynamic>(
          'https://passport.aliyundrive.com/newlogin/qrcode/generate.do',
          queryParameters: const {'appName': 'aliyun_drive', 'fromSite': '52', 'appEntrance': 'web'},
          cancelToken: cancelToken,
          options: Options(headers: {'User-Agent': _ua}),
        );
        final map = decodeJsonOrJsonp(resp.data);
        final content = map['content'] is Map ? Map<String, dynamic>.from(map['content']) : const <String, dynamic>{};
        final data = content['data'] is Map ? Map<String, dynamic>.from(content['data']) : const <String, dynamic>{};
        final qrText = '${data['codeContent'] ?? ''}'.trim();
        final ck = '${data['ck'] ?? ''}'.trim();
        if (qrText.isEmpty || ck.isEmpty) {
          throw StateError('获取阿里云盘二维码失败');
        }
        return NetdiskQrSession(
          provider: 'alipan',
          token: ck,
          qrText: qrText,
          reqId: reqId,
          extra: {'t': '${data['t'] ?? ''}'},
        );
      default:
        throw UnsupportedError('不支持的扫码平台: $provider');
    }
  }

  static Future<NetdiskQrPollResult> pollSession(
    NetdiskQrSession session, {
    Dio? dio,
    CancelToken? cancelToken,
  }) async {
    final client = dio ?? _defaultDio();
    switch (session.provider) {
      case 'quark':
        return _pollCasQr(
          session: session,
          pollUrl: 'https://uop.quark.cn/cas/ajax/getServiceTicketByQrcodeToken',
          clientId: '532',
          accountInfoUrl: 'https://pan.quark.cn/account/info',
          configUrl: 'https://drive-pc.quark.cn/1/clouddrive/config?pr=ucpro&fr=pc',
          referer: 'https://pan.quark.cn/',
          dio: client,
          cancelToken: cancelToken,
        );
      case 'uc':
        return _pollCasQr(
          session: session,
          pollUrl: 'https://api.open.uc.cn/cas/ajax/getServiceTicketByQrcodeToken',
          clientId: '381',
          accountInfoUrl: 'https://drive.uc.cn/account/info',
          configUrl: 'https://pc-api.uc.cn/1/clouddrive/config?pr=UCBrowser&fr=pc',
          referer: 'https://drive.uc.cn/',
          dio: client,
          cancelToken: cancelToken,
        );
      case 'baidu':
        return _pollBaiduQr(session, client, cancelToken: cancelToken);
      case 'alipan':
        return _pollAlipanQr(session, client, cancelToken: cancelToken);
      default:
        return const NetdiskQrPollResult(state: NetdiskQrState.error, message: '不支持的网盘类型');
    }
  }

  static Future<NetdiskQrSession> _createCasQrSession({
    required String provider,
    required String reqId,
    required String apiUrl,
    required String clientId,
    required String Function(String token) qrBuilder,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    final resp = await dio.get<dynamic>(
      apiUrl,
      queryParameters: {'client_id': clientId, 'v': '1.2', 'request_id': reqId},
      cancelToken: cancelToken,
      options: Options(headers: {'User-Agent': _ua}),
    );
    final map = decodeJsonOrJsonp(resp.data);
    final data = map['data'] is Map ? map['data'] as Map : const {};
    final members = data['members'] is Map ? data['members'] as Map : const {};
    final token = '${members['token'] ?? ''}'.trim();
    if (token.isEmpty) {
      throw StateError('${map['message'] ?? '生成二维码失败'}');
    }
    return NetdiskQrSession(
      provider: provider,
      token: token,
      qrText: qrBuilder(token),
      reqId: reqId,
    );
  }

  static Future<NetdiskQrPollResult> _pollCasQr({
    required NetdiskQrSession session,
    required String pollUrl,
    required String clientId,
    required String accountInfoUrl,
    required String configUrl,
    required String referer,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    final resp = await dio.get<dynamic>(
      pollUrl,
      queryParameters: {
        'client_id': clientId,
        'v': '1.2',
        'request_id': session.reqId,
        'token': session.token,
      },
      cancelToken: cancelToken,
      options: Options(headers: {'User-Agent': _ua}, validateStatus: (_) => true),
    );
    final map = decodeJsonOrJsonp(resp.data);
    final status = int.tryParse('${map['status'] ?? 0}') ?? 0;
    if (status == 50004002) {
      return const NetdiskQrPollResult(state: NetdiskQrState.expired, message: '二维码已过期，请刷新');
    }
    if (status != 2000000) {
      return const NetdiskQrPollResult(state: NetdiskQrState.waiting, message: '等待扫码...');
    }
    final data = map['data'] is Map ? map['data'] as Map : const {};
    final members = data['members'] is Map ? data['members'] as Map : const {};
    final ticket = '${members['service_ticket'] ?? ''}'.trim();
    if (ticket.isEmpty) {
      return const NetdiskQrPollResult(state: NetdiskQrState.waiting, message: '等待确认...');
    }

    final jar = <String, String>{};
    absorbSetCookies(resp.headers, jar);

    final infoResp = await dio.get<dynamic>(
      accountInfoUrl,
      queryParameters: {'st': ticket, 'fr': 'pc', 'platform': 'pc'},
      cancelToken: cancelToken,
      options: Options(headers: {'User-Agent': _ua, 'Referer': referer}, validateStatus: (_) => true),
    );
    absorbSetCookies(infoResp.headers, jar);
    final infoMap = decodeJsonOrJsonp(infoResp.data);
    final infoData = infoMap['data'] is Map ? infoMap['data'] as Map : const {};
    final nick = '${infoData['nickname'] ?? infoData['name'] ?? ''}'.trim();

    final cfgResp = await dio.get<dynamic>(
      configUrl,
      cancelToken: cancelToken,
      options: Options(
        headers: {
          'User-Agent': _ua,
          'Referer': referer,
          if (jar.isNotEmpty) 'Cookie': formatCookieHeader(jar),
        },
        validateStatus: (_) => true,
      ),
    );
    absorbSetCookies(cfgResp.headers, jar);

    final cookie = formatCookieHeader(jar);
    if (cookie.isEmpty) {
      return const NetdiskQrPollResult(state: NetdiskQrState.error, message: '扫码成功但未获取到登录 Cookie');
    }
    return NetdiskQrPollResult(
      state: NetdiskQrState.confirmed,
      message: '登录成功',
      credential: cookie,
      accountName: nick,
    );
  }

  static Future<NetdiskQrPollResult> _pollBaiduQr(
    NetdiskQrSession session,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    try {
      final resp = await dio.get<dynamic>(
        'https://passport.baidu.com/channel/unicast',
        queryParameters: {
          'channel_id': session.token,
          'tpl': 'netdisk',
          'apiver': 'v3',
          'tt': DateTime.now().millisecondsSinceEpoch,
        },
        cancelToken: cancelToken,
        options: Options(
          headers: {'User-Agent': _ua},
          receiveTimeout: const Duration(seconds: 4),
          validateStatus: (_) => true,
        ),
      );
      final map = decodeJsonOrJsonp(resp.data);
      final errno = int.tryParse('${map['errno'] ?? -1}') ?? -1;
      if (errno != 0) {
        return const NetdiskQrPollResult(state: NetdiskQrState.waiting, message: '等待扫码...');
      }
      final ch = decodeJsonOrJsonp(map['channel_v']);
      final chStatus = int.tryParse('${ch['status'] ?? -1}') ?? -1;
      final v = '${ch['v'] ?? ''}'.trim();
      if (chStatus == 1) {
        return const NetdiskQrPollResult(state: NetdiskQrState.scanned, message: '已扫码，请在手机端确认');
      }
      if (v.isEmpty) {
        return const NetdiskQrPollResult(state: NetdiskQrState.waiting, message: '等待确认...');
      }
      final loginResp = await dio.get<dynamic>(
        'https://passport.baidu.com/v3/login/main/qrbdusslogin',
        queryParameters: {
          'v': DateTime.now().millisecondsSinceEpoch,
          'bduss': v,
          'u': 'https://pan.baidu.com/disk/main',
          'loginVersion': 'v4',
          'qrcode': '1',
          'tpl': 'netdisk',
          'apiver': 'v3',
        },
        cancelToken: cancelToken,
        options: Options(
          headers: {'User-Agent': _ua, 'Referer': 'https://pan.baidu.com/'},
          followRedirects: false,
          validateStatus: (_) => true,
        ),
      );
      final jar = <String, String>{};
      absorbSetCookies(loginResp.headers, jar);
      if (jar.isNotEmpty) {
        final stResp = await dio.get<dynamic>(
          'https://pan.baidu.com/api/loginStatus?clienttype=0&app_id=250528',
          cancelToken: cancelToken,
          options: Options(
            headers: {
              'User-Agent': _ua,
              'Referer': 'https://pan.baidu.com/',
              'Cookie': formatCookieHeader(jar),
            },
            validateStatus: (_) => true,
          ),
        );
        absorbSetCookies(stResp.headers, jar);
      }
      final cookie = formatCookieHeader(jar);
      if (cookie.isEmpty) {
        return const NetdiskQrPollResult(state: NetdiskQrState.error, message: '百度扫码确认成功，但未返回 BDUSS');
      }
      return NetdiskQrPollResult(state: NetdiskQrState.confirmed, message: '登录成功', credential: cookie);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.receiveTimeout || e.type == DioExceptionType.connectionTimeout) {
        return const NetdiskQrPollResult(state: NetdiskQrState.waiting, message: '等待扫码...');
      }
      if (CancelToken.isCancel(e)) {
        return const NetdiskQrPollResult(state: NetdiskQrState.cancelled);
      }
      rethrow;
    }
  }

  static Future<NetdiskQrPollResult> _pollAlipanQr(
    NetdiskQrSession session,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    final resp = await dio.post<dynamic>(
      'https://passport.aliyundrive.com/newlogin/qrcode/query.do?appName=aliyun_drive&fromSite=52&_bx-v=2.0.31',
      data: {
        't': '${session.extra['t'] ?? ''}',
        'ck': session.token,
        'appName': 'aliyun_drive',
        'appEntrance': 'web',
        'isMobile': 'false',
        'lang': 'zh_CN',
        'returnUrl': '',
        'fromSite': '52',
        'bizParams': '',
        'navlanguage': 'zh-CN',
        'navPlatform': 'Win32',
      },
      cancelToken: cancelToken,
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        headers: {'User-Agent': _ua},
        validateStatus: (_) => true,
      ),
    );
    final map = decodeJsonOrJsonp(resp.data);
    final content = map['content'] is Map ? map['content'] as Map : const {};
    final data = content['data'] is Map ? content['data'] as Map : const {};
    final status = '${data['qrCodeStatus'] ?? 'NEW'}'.trim().toUpperCase();
    if (status == 'SCANED') {
      return const NetdiskQrPollResult(state: NetdiskQrState.scanned, message: '已扫码，请在手机端确认');
    }
    if (status == 'EXPIRED' || status == 'CANCELED') {
      return const NetdiskQrPollResult(state: NetdiskQrState.expired, message: '二维码已过期，请刷新');
    }
    if (status != 'CONFIRMED') {
      return const NetdiskQrPollResult(state: NetdiskQrState.waiting, message: '等待扫码...');
    }
    final bizExtRaw = '${data['bizExt'] ?? ''}'.trim();
    if (bizExtRaw.isEmpty) {
      return const NetdiskQrPollResult(state: NetdiskQrState.error, message: '扫码成功但缺少授权载荷');
    }
    final decoded = utf8.decode(base64Decode(bizExtRaw), allowMalformed: true);
    final bizMap = decodeJsonOrJsonp(decoded);
    final pds = bizMap['pds_login_result'] is Map ? bizMap['pds_login_result'] as Map : bizMap;
    final refreshToken = '${pds['refreshToken'] ?? pds['refresh_token'] ?? ''}'.trim();
    final nick = '${pds['nickName'] ?? pds['nickname'] ?? ''}'.trim();
    if (refreshToken.isEmpty) {
      return const NetdiskQrPollResult(state: NetdiskQrState.error, message: '未获取到阿里云盘 refreshToken');
    }
    return NetdiskQrPollResult(
      state: NetdiskQrState.confirmed,
      message: '登录成功',
      credential: refreshToken,
      accountName: nick,
    );
  }

  static void absorbSetCookies(Headers headers, Map<String, String> jar) {
    final list = headers['set-cookie'] ?? const <String>[];
    for (final line in list) {
      final first = line.split(';').first.trim();
      final eq = first.indexOf('=');
      if (eq <= 0) continue;
      final k = first.substring(0, eq).trim();
      final v = first.substring(eq + 1).trim();
      if (k.isNotEmpty && v.isNotEmpty) {
        jar[k] = v;
      }
    }
  }

  static String formatCookieHeader(Map<String, String> jar) =>
      jar.entries.map((e) => '${e.key}=${e.value}').join('; ');

  static Map<String, dynamic> decodeJsonOrJsonp(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is! String) return const {};
    var txt = raw.trim();
    if (txt.isEmpty) return const {};
    if (!txt.startsWith('{')) {
      final start = txt.indexOf('{');
      final end = txt.lastIndexOf('}');
      if (start >= 0 && end > start) {
        txt = txt.substring(start, end + 1);
      }
    }
    try {
      final parsed = jsonDecode(txt);
      if (parsed is Map) return Map<String, dynamic>.from(parsed);
    } catch (_) {}
    return const {};
  }

  static Dio _defaultDio() => Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 12),
          receiveTimeout: const Duration(seconds: 12),
        ),
      );
}
