import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../../lib/core/database/app_database.dart';
import '../../lib/core/toolkits/dsl_toolkit_catalog_router.dart';
import '../../lib/core/toolkits/netdisk_account_store.dart';
import '../../lib/core/toolkits/netdisk_qr_login_service.dart';
import '../../lib/core/toolkits/netdisk_share_resolver.dart';

class _MockQrDioAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;

  _MockQrDioAdapter(this.handler);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);
}

ResponseBody _jsonBody(dynamic data, {Map<String, List<String>>? headers}) => ResponseBody.fromString(
      jsonEncode(data),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
        if (headers != null) ...headers,
      },
    );

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('四网盘扫码登录与工具包复用能力', () {
    setUp(() async {
      await AppDatabase.instance.putVar(NetdiskAccountStore.storageKey, '{}');
      for (final p in NetdiskAccountStore.providers.keys) {
        await NetdiskAccountStore.clearAccount(p);
      }
    });

    test('NetdiskQrLoginService 支持夸克创建二维码与扫码确认换取 Cookie', () async {
      final dio = Dio();
      dio.httpClientAdapter = _MockQrDioAdapter((opts) async {
        final u = opts.uri.toString();
        if (u.contains('getTokenForQrcodeLogin')) {
          return _jsonBody({
            'status': 2000000,
            'data': {'members': {'token': 'tk_quark_1'}}
          });
        }
        if (u.contains('getServiceTicketByQrcodeToken')) {
          return _jsonBody({
            'status': 2000000,
            'data': {'members': {'service_ticket': 'st_quark_1'}}
          });
        }
        if (u.contains('pan.quark.cn/account/info')) {
          return _jsonBody(
            {'data': {'nickname': '夸克测试用户'}},
            headers: {
              'set-cookie': ['__pus=abc123; Path=/; HttpOnly']
            },
          );
        }
        if (u.contains('drive-pc.quark.cn/1/clouddrive/config')) {
          return _jsonBody(
            {'status': 200},
            headers: {
              'set-cookie': ['__puus=xyz789; Path=/; HttpOnly']
            },
          );
        }
        return _jsonBody({});
      });

      final session = await NetdiskQrLoginService.createSession('quark', dio: dio);
      expect(session.qrText, contains('su.quark.cn/4_eMHBJ?token=tk_quark_1'));

      final poll = await NetdiskQrLoginService.pollSession(session, dio: dio);
      expect(poll.state, NetdiskQrState.confirmed);
      expect(poll.accountName, '夸克测试用户');
      expect(poll.credential, contains('__pus=abc123'));
      expect(poll.credential, contains('__puus=xyz789'));
    });

    test('NetdiskQrLoginService 支持阿里云盘二维码与 CONFIRMED bizExt refreshToken 解码', () async {
      final bizExt = base64Encode(utf8.encode(jsonEncode({
        'pds_login_result': {'refreshToken': 'ali_rt_999', 'nickName': '阿里测试号'}
      })));
      final dio = Dio();
      dio.httpClientAdapter = _MockQrDioAdapter((opts) async {
        final u = opts.uri.toString();
        if (u.contains('qrcode/generate.do')) {
          return _jsonBody({
            'content': {
              'data': {
                'codeContent': 'https://passport.aliyundrive.com/qrcodeCheck.htm?lgToken=abc',
                'ck': 'ck_ali_1',
                't': 1700000,
              }
            }
          });
        }
        if (u.contains('qrcode/query.do')) {
          return _jsonBody({
            'content': {
              'data': {'qrCodeStatus': 'CONFIRMED', 'bizExt': bizExt}
            }
          });
        }
        return _jsonBody({});
      });

      final session = await NetdiskQrLoginService.createSession('alipan', dio: dio);
      expect(session.qrText, contains('qrcodeCheck.htm'));

      final poll = await NetdiskQrLoginService.pollSession(session, dio: dio);
      expect(poll.state, NetdiskQrState.confirmed);
      expect(poll.accountName, '阿里测试号');
      expect(poll.credential, 'ali_rt_999');
    });

    test('NetdiskShareResolver 可使用本机扫码阿里云盘 refresh_token 解析 alipan.com/s/ 分享', () async {
      await NetdiskAccountStore.saveAccount('alipan', 'ali_rt_saved');
      final dio = Dio();
      dio.httpClientAdapter = _MockQrDioAdapter((opts) async {
        final u = opts.uri.toString();
        if (u.contains('/v2/account/token')) {
          return _jsonBody({'access_token': 'acc_ali_1'});
        }
        if (u.contains('/v2/share_link/get_share_token')) {
          return _jsonBody({'share_token': 'st_ali_1'});
        }
        if (u.contains('/adrive/v2/file/list_by_share')) {
          return _jsonBody({
            'items': [
              {'file_id': 'f_vid_1', 'name': 'Sample.mp4', 'type': 'file', 'category': 'video'}
            ]
          });
        }
        if (u.contains('/v2/file/get_share_link_download_url')) {
          return _jsonBody({'url': 'https://bj29.cn-beijing.data.alicloudccp.com/video.mp4'});
        }
        return _jsonBody({});
      });

      final res = await NetdiskShareResolver.resolveSharePlay('https://www.alipan.com/s/testShareId', dio);
      expect(res['provider'], 'alipan');
      expect(res['title'], 'Sample.mp4');
      expect('${res['url']}', startsWith('https://bj29.cn-beijing.data.alicloudccp.com/video.mp4@Referer='));
    });

    test('DslToolkitCatalogRouter 在已扫码登录夸克与阿里云盘后自动将其暴露为个人网盘可浏览驱动', () async {
      await NetdiskAccountStore.saveAccount('quark', '__puus=q123');
      await NetdiskAccountStore.saveAccount('alipan', 'rt_a123', accountName: '测试云盘');

      final dio = Dio();
      final drives = await DslToolkitCatalogRouter.queryToolkit(
        const {'toolkit': 'netdisk', 'action': 'listDrives'},
        dio,
      ) as List;

      final ids = drives.map((d) => '${d['id']}').toList();
      expect(ids, contains('virtual-netdisk-quark'));
      expect(ids, contains('virtual-netdisk-alipan'));
    });
  });
}
