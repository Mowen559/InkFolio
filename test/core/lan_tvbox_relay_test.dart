import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/sync/lan_sync_service.dart';
import 'package:deepcloud_mobile/core/toolkits/lan_rpc_host_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/lan_tvbox_relay_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/neutral_lan_rpc_bridge.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    final db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 1, onCreate: DatabaseSchemaMigrator.createDB),
    );
    await DatabaseSchemaMigrator.ensureTableColumns(db);
    AppDatabase.instance.setDatabaseForTesting(db);
  });

  tearDown(() async {
    await NeutralLanRpcBridge.stopServer();
    AppDatabase.instance.setDatabaseForTesting(null);
  });

  test('NeutralLanRpcBridge defaults to isolated port 19898, enforces token, and avoids port collision', () async {
    expect(NeutralLanRpcBridge.defaultRpcPort, 19898);
    final occupied = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => occupied.close(force: true));

    final actualPort = await NeutralLanRpcBridge.startServer(port: occupied.port, token: '952711');
    expect(actualPort, greaterThan(0));
    expect(actualPort, isNot(equals(occupied.port)));
    expect(NeutralLanRpcBridge.isServerRunning, isTrue);

    final dio = Dio();
    final pingResp = await dio.get<dynamic>('http://127.0.0.1:$actualPort/ping');
    expect(pingResp.statusCode, 200);
    expect(pingResp.data['ok'], isTrue);

    final forbidden = await dio.post<dynamic>(
      'http://127.0.0.1:$actualPort/dsl/invoke',
      data: const {'appId': 'missing'},
      options: Options(validateStatus: (_) => true),
    );
    expect(forbidden.statusCode, 403);
    dio.close(force: true);
  });

  test('NeutralLanRpcBridge.invokePeer blocks recursive forwarding inside #dcLanRpcHop zone', () async {
    await NeutralLanRpcBridge.saveConfig(endpoint: 'http://127.0.0.1:19898', token: 'abc');
    final out = await runZoned(
      () => NeutralLanRpcBridge.invokePeer(Dio(), payload: const {'pipeline': 'resolveCatalogStage'}),
      zoneValues: const {#dcLanRpcHop: true},
    );
    expect(out, isNull);
  });

  test('LanPeerDevice and LanTvboxRelayHelper pairPeer + ensureServerToken persist LAN config', () async {
    await NeutralLanRpcBridge.saveConfig(endpoint: '', token: '');
    const peer = LanPeerDevice(
      deviceId: 'android_01',
      deviceName: 'Pixel 8 (Android)',
      platform: 'android',
      ip: '192.168.1.88',
      port: 19890,
      lastSeenMs: 1700000000000,
      lanRpcPort: 19898,
      capabilities: ['tvbox_jar'],
    );
    expect(peer.hasLanRpc, isTrue);
    expect(peer.lanRpcEndpoint, 'http://192.168.1.88:19898');

    final token = await NeutralLanRpcBridge.ensureServerToken();
    expect(token.length, 6);

    final savedEp = await LanTvboxRelayHelper.pairPeer(peer, token: '654321');
    expect(savedEp, 'http://192.168.1.88:19898');

    final cfg = await NeutralLanRpcBridge.loadConfig();
    expect(cfg.endpoint, 'http://192.168.1.88:19898');
    expect(cfg.token, '654321');
  });

  test('LanTvboxRelayHelper builds structured desktop guidance instead of silent empty lists', () {
    expect(LanTvboxRelayHelper.isEmptyOrUnsupported(const []), isTrue);
    expect(LanTvboxRelayHelper.isEmptyOrUnsupported({'supported': false}), isTrue);
    expect(LanTvboxRelayHelper.isEmptyOrUnsupported([{'id': '1'}]), isFalse);

    final unconfiguredList = LanTvboxRelayHelper.buildDesktopGuidance(
      stage: 'list',
      itemId: '',
      title: '',
      hasConfiguredPeer: false,
    ) as List;
    expect(unconfiguredList.first['id'], '__lan_guide__');
    expect('${unconfiguredList.first['title']}', contains('局域网'));

    final offlineDetail = LanTvboxRelayHelper.buildDesktopGuidance(
      stage: 'detail',
      itemId: 'v1',
      title: '测试影片',
      hasConfiguredPeer: true,
    ) as Map;
    expect('${offlineDetail['description']}', contains('暂不可达'));

    const missingJarErr = 'Bad state: 未找到本地 Spider Jar 文件 (D:\\QQ\\Download\\jar\\spider.jar)：请确认订阅同级目录存在该 Jar 文件';
    expect(LanTvboxRelayHelper.isLocalAssetError(missingJarErr), isTrue);
    final missingList = LanTvboxRelayHelper.buildDesktopGuidance(
      stage: 'list',
      itemId: '',
      title: '',
      hasConfiguredPeer: false,
      localError: missingJarErr,
    ) as List;
    expect(missingList.first['id'], '__local_asset_err__');
    expect(missingList.first['badge'], '缺少文件');
    expect('${missingList.first['subtitle']}', isNot(contains('手机节点')));

    final missingCats = LanTvboxRelayHelper.buildDesktopGuidance(
      stage: 'categories',
      itemId: '',
      title: '',
      hasConfiguredPeer: false,
      localError: missingJarErr,
    ) as List;
    expect(missingCats.first['label'], '缺少本地文件');
    expect(missingCats.first['value'], '__local_asset_err__');
  });

  test('LanRpcHostHelper /dsl/pair/request requires phone confirmation and issues token only when approved', () async {
    await NeutralLanRpcBridge.saveConfig(endpoint: '', token: '');
    final port = await NeutralLanRpcBridge.startServer(port: 0, token: 'init99');
    final dio = Dio();
    addTearDown(() {
      LanRpcHostHelper.pairingPromptHandler = null;
      dio.close(force: true);
    });

    LanRpcHostHelper.pairingPromptHandler = (_, __) async => false;
    final rejected = await LanRpcHostHelper.requestPairPeer(dio, endpoint: 'http://127.0.0.1:$port', title: 'TestPhone');
    expect(rejected['ok'], isFalse);
    expect((await NeutralLanRpcBridge.loadConfig()).endpoint, isEmpty);

    LanRpcHostHelper.pairingPromptHandler = (_, __) async => true;
    final approved = await LanRpcHostHelper.requestPairPeer(dio, endpoint: 'http://127.0.0.1:$port', title: 'TestPhone');
    expect(approved['ok'], isTrue);
    final cfg = await NeutralLanRpcBridge.loadConfig();
    expect(cfg.endpoint, 'http://127.0.0.1:$port');
    expect(cfg.token, isNotEmpty);
  });
}
