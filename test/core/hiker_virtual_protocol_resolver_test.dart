import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/network/hiker_virtual_protocol_resolver.dart';
import 'package:deepcloud_mobile/core/engine/mobile_sync_http_transport.dart';
import 'package:deepcloud_mobile/core/network/http_client.dart';

void main() {
  group('HikerVirtualProtocolResolver 虚拟协议解析与零网络中继测试', () {
    test('1. isVirtualProtocol 正确判定协议族', () {
      expect(HikerVirtualProtocolResolver.isVirtualProtocol('hiker://empty'), isTrue);
      expect(HikerVirtualProtocolResolver.isVirtualProtocol('hiker://home'), isTrue);
      expect(HikerVirtualProtocolResolver.isVirtualProtocol('hiker://assets/beautify.js'), isTrue);
      expect(HikerVirtualProtocolResolver.isVirtualProtocol('file:///data/local/tmp'), isTrue);
      expect(HikerVirtualProtocolResolver.isVirtualProtocol('https://example.com/api'), isFalse);
    });

    test('2. hiker://empty 0ms 本地即时返回 200', () async {
      final res = await HikerVirtualProtocolResolver.resolve('hiker://empty');
      expect(res.handled, isTrue);
      expect(res.statusCode, 200);
      expect(res.body, '');
    });

    test('3. hiker://assets/* 内置与动态注册资产解析', () async {
      // 内置 beautify.js
      final beautify = await HikerVirtualProtocolResolver.resolve('hiker://assets/beautify.js');
      expect(beautify.handled, isTrue);
      expect(beautify.body.contains('js_beautify'), isTrue);

      // 动态注册资产
      HikerVirtualProtocolResolver.registerAsset('customPlugin.js', 'console.log("hello");');
      final custom = await HikerVirtualProtocolResolver.resolve('hiker://assets/customPlugin.js');
      expect(custom.handled, isTrue);
      expect(custom.body, 'console.log("hello");');
    });

    test('4. MobileSyncHttpTransport 拦截 hiker://empty 并返回标准信封', () async {
      final envelopeJson = await MobileSyncHttpTransport.execute(
        rawUrl: 'hiker://empty',
        withHeaders: true,
      );
      final envelope = jsonDecode(envelopeJson) as Map<String, dynamic>;
      expect(envelope['statusCode'], 200);
      expect(envelope['body'], '');
      expect(envelope['url'], 'hiker://empty');
    });

    test('5. AppHttpClient.fetchText 拦截 hiker://empty', () async {
      final result = await AppHttpClient.instance.fetchText('hiker://empty');
      expect(result, '');
    });
  });
}
