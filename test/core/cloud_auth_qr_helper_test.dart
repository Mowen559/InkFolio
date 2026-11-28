import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_qr_helper.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_token_helper.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';

class _MockQrAdapter implements HttpClientAdapter {
  final Map<String, dynamic> Function(RequestOptions options) handler;
  _MockQrAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final result = handler(options);
    final bytes = utf8.encode(jsonEncode(result));
    return ResponseBody.fromBytes(
      bytes,
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

String _jwtWithUser({required String sub, required String userName}) {
  String b64(Map<String, dynamic> m) => base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final exp = DateTime.now().add(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000;
  return '${b64({'alg': 'RS256', 'typ': 'JWT'})}.${b64({
        'sub': sub,
        'userName': userName,
        'sid': 'qr-sid-1',
        'jti': 'qr-jti-1',
        'exp': exp,
      })}.sig';
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<Database> openIsolatedDb() async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 9,
        onCreate: DatabaseSchemaMigrator.createDB,
        onOpen: DatabaseSchemaMigrator.onOpen,
      ),
    );
    AppDatabase.instance.setDatabaseForTesting(db);
    return db;
  }

  group('跨端扫码登录与 TV 设备槽位测试', () {
    test('parseQrInput 支持 deepcloud URL、6 位配对码与原始 ticket 解析', () {
      final fromUrl = CloudAuthQrHelper.parseQrInput('deepcloud://qr-login?ticket=abc123def4567890');
      expect(fromUrl.ticket, 'abc123def4567890');
      expect(fromUrl.pairCode, isNull);

      final fromCode = CloudAuthQrHelper.parseQrInput(' 482910 ');
      expect(fromCode.pairCode, '482910');
      expect(fromCode.ticket, isNull);

      final invalid = CloudAuthQrHelper.parseQrInput('not-a-valid-qr');
      expect(invalid.ticket, isNull);
      expect(invalid.pairCode, isNull);
    });

    test('resolveDeviceContext 在 TV 模式下输出 native-tv 与 TV 设备槽位', () async {
      final db = await openIsolatedDb();
      addTearDown(() async {
        DeviceProfile.overrideMode = FormFactorOverride.auto;
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      });

      final tvCtx = await CloudAuthTokenHelper.resolveDeviceContext(isTv: true);
      expect(tvCtx.clientHeader, 'native-tv');
      expect(tvCtx.device['type'], 'TV');
      expect(tvCtx.device['name'], 'DeepCloud TV');
      expect(tvCtx.device['publicKey'], isNotEmpty);
    });

    test('完整扫码建码 -> 轮询确认 -> 换票落库与移动端 DPoP 扫码授权', () async {
      final db = await openIsolatedDb();
      final auth = CloudAuthService.instance;
      addTearDown(() async {
        await auth.logout();
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      });

      final recordedHeaders = <String, Map<String, dynamic>>{};
      final dio = Dio();
      dio.httpClientAdapter = _MockQrAdapter((opts) {
        recordedHeaders[opts.uri.path] = Map<String, dynamic>.from(opts.headers);
        if (opts.path.endsWith('/qr/create')) {
          expect(opts.headers['X-DeepCloud-Client'], 'native-tv');
          return {
            'code': 200,
            'data': {
              'ticket': 't-001',
              'pairCode': '654321',
              'qrContent': 'deepcloud://qr-login?ticket=t-001',
              'expiresIn': 180,
            },
          };
        }
        if (opts.path.endsWith('/qr/status')) {
          return {
            'code': 200,
            'data': {
              'status': 'CONFIRMED',
              'expiresIn': 120,
              'exchangeCode': 'ex-999',
            },
          };
        }
        if (opts.path.endsWith('/qr/exchange')) {
          final expectedHeader = (Platform.isWindows || Platform.isMacOS || Platform.isLinux)
              ? 'flutter-desktop'
              : 'native-phone';
          expect(opts.headers['X-DeepCloud-Client'], expectedHeader);
          return {
            'code': 200,
            'data': {
              'accessToken': _jwtWithUser(sub: '42', userName: 'alice'),
              'refreshToken': 'rt-qr-42',
              'expiresIn': 10800,
            },
          };
        }
        if (opts.path.endsWith('/qr/scan')) {
          return {
            'code': 200,
            'data': {
              'ticket': 't-001',
              'pairCode': '654321',
              'deviceType': 'TV',
              'deviceName': 'DeepCloud TV',
              'clientIp': '192.168.1.20',
              'slotOccupied': true,
              'occupiedDeviceName': '旧客厅电视',
            },
          };
        }
        return {'code': 200, 'data': null};
      });
      auth.dioForTesting = dio;

      final created = await CloudAuthQrHelper.createQrSession(
        dio: dio,
        serverBaseUrl: auth.serverBaseUrl,
        isTv: true,
      );
      expect(created.ticket, 't-001');
      expect(created.pairCode, '654321');

      final status = await CloudAuthQrHelper.pollQrStatus(
        dio: dio,
        serverBaseUrl: auth.serverBaseUrl,
        ticket: created.ticket,
      );
      expect(status.status, 'CONFIRMED');
      expect(status.exchangeCode, 'ex-999');

      final exchanged = await CloudAuthQrHelper.exchangeQrTokens(
        dio: dio,
        serverBaseUrl: auth.serverBaseUrl,
        ticket: created.ticket,
        exchangeCode: status.exchangeCode!,
        isTv: false,
      );
      expect(await CloudAuthQrHelper.applyQrTokens(auth, exchanged), isTrue);
      expect(auth.isLoggedIn, isTrue);
      expect(auth.userId, '42');
      expect(auth.username, 'alice');

      final scanInfo = await CloudAuthQrHelper.scanQrCode(auth: auth, pairCode: '654321');
      expect(scanInfo.deviceType, 'TV');
      expect(scanInfo.slotOccupied, isTrue);
      expect(scanInfo.occupiedDeviceName, '旧客厅电视');
      expect(recordedHeaders['/api/v1/auth/qr/scan']?['Authorization'], startsWith('Bearer '));
      expect(recordedHeaders['/api/v1/auth/qr/scan']?['X-Device-Proof'], isNotEmpty);

      await CloudAuthQrHelper.confirmQrLogin(auth: auth, ticket: 't-001', replaceConfirmed: true);
      expect(recordedHeaders['/api/v1/auth/qr/confirm']?['X-Device-Proof'], isNotEmpty);
    });
  });
}
