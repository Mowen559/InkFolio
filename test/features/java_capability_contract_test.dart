import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/engine/bridge/native_java_host.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
      'real runtime preserves mappings and rejects unknown Android/DEX capabilities',
      () async {
    final engine = HikerJsEngine(
        rule: HikerRule(
            id: 'java-cap', title: 'Java contract', url: 'hiker://empty'));
    addTearDown(engine.close);
    await engine
        .initSandbox(currentUrl: 'hiker://empty', initialVariables: const {});
    final result = engine.jsRuntime.evaluate(r'''
      (function(){
        var error = {};
        try { findJavaClass('hiker://files/demo.dex', 'example.Unknown'); }
        catch(e) { error = {name:e.name,code:e.code}; }
        var Xml = findJavaClass('', 'fr.arnaudguyon.xmltojsonlib.XmlToJson$Builder');
        return JSON.stringify({known:hasJavaClass('java.nio.IntBuffer'),missing:hasJavaClass('android.missing.Class'),
          xml:typeof Xml,python:typeof findJavaClass('com.chaquo.python.Python').getInstance,
          caps:getRuntimeCapabilities(),error:error});
      })()
    ''');
    expect(result.isError, isFalse, reason: result.stringResult);
    final data = jsonDecode(result.stringResult) as Map;
    expect(data['known'], isTrue);
    expect(data['missing'], isFalse);
    expect(data['xml'], 'function');
    expect(data['python'], 'function');
    expect(data['caps']['runtime']['platform'], Platform.operatingSystem);
    expect(data['caps']['java']['dexExecution'], isFalse);
    expect(data['error'], {
      'name': 'HikerCapabilityError',
      'code': 'HIKER_CAPABILITY_UNAVAILABLE'
    });
  });

  test(
      'native MethodChannel preserves root/session and cannot infer readiness from Android',
      () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(NativeJavaHost.channel, (call) async {
      expect(call.arguments['session'], 'fixture-session');
      expect(call.arguments['root'], '/private/rules');
      return {
        'ok': true,
        'value': {
          'nativeClassBridge': true,
          'androidRuntime': true,
          'dexExecution': true
        }
      };
    });
    addTearDown(
        () => messenger.setMockMethodCallHandler(NativeJavaHost.channel, null));
    final result = await NativeJavaHost.invoke({'op': 'capabilities'},
        session: 'fixture-session',
        filesDirectory: '/private/rules',
        androidForTesting: true);
    expect(result['ok'], isTrue);
    messenger.setMockMethodCallHandler(
        NativeJavaHost.channel, (_) => throw MissingPluginException());
    final absent = await NativeJavaHost.invoke({'op': 'capabilities'},
        session: 'fixture-session',
        filesDirectory: '/private/rules',
        androidForTesting: true);
    expect(absent['ok'], isFalse);
    final apple = await NativeJavaHost.invoke({'op': 'capabilities'},
        session: 'fixture-session',
        filesDirectory: '/private/rules',
        androidForTesting: false);
    expect(apple['ok'], isFalse);
  });
}
