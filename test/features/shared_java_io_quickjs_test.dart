import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/engine/bridge/random_access_file_bridge.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('real platform JS engine executes the shared Java I/O behavior fixture',
      () async {
    final root = Directory.systemTemp.createTempSync('quickjs-java-io-');
    final engine = HikerJsEngine(
      rule: HikerRule(
          id: 'java-io-contract',
          title: 'Java I/O contract',
          url: 'hiker://empty'),
      ruleFilesDirectory: root.path,
    );
    addTearDown(() async {
      await engine.close();
      root.deleteSync(recursive: true);
    });
    await engine
        .initSandbox(currentUrl: 'hiker://empty', initialVariables: const {});
    final script = File('../docs/contracts/fixtures/hiker-java-io-contract.js')
        .readAsStringSync();
    final result = engine.jsRuntime.evaluate(script);
    expect(result.isError, isFalse, reason: result.stringResult);
    expect(jsonDecode(result.stringResult), {
      'integers': [5238665, -1],
      'stream': [1, 128, 255, 2],
      'bytes': [0, 0, -128, -1, 0, 0, 0, 0],
      'length': 3,
      'cipherBytes': 16,
    });
    expect(File('${root.path}/java-io-contract.bin').readAsBytesSync(),
        [0, 0, 128]);
  });

  test('file host rejects escaped paths, bounds and writes after disposal', () {
    final root = Directory.systemTemp.createTempSync('quickjs-file-host-');
    addTearDown(() => root.deleteSync(recursive: true));
    final bridge = RandomAccessFileBridge(root.path);
    addTearDown(bridge.close);
    Map<String, dynamic> call(Map<String, dynamic> args) =>
        jsonDecode(bridge.invoke(jsonEncode(args))) as Map<String, dynamic>;
    expect(
        call({
          'op': 'open',
          'path': '${root.parent.path}/outside.bin',
          'mode': 'rw'
        })['ok'],
        isFalse);
    expect(
        call({
          'op': 'open',
          'path': 'hiker://files/../outside.bin',
          'mode': 'rw'
        })['ok'],
        isFalse);
    final handle =
        call({'op': 'open', 'path': 'hiker://files/test.bin', 'mode': 'rw'})[
            'value'];
    expect(call({'op': 'truncate', 'handle': handle, 'size': 67108865})['ok'],
        isFalse);
    expect(
        call({'op': 'read', 'handle': handle, 'position': 0, 'length': 65537})[
            'ok'],
        isFalse);
    bridge.close();
    expect(call({'op': 'length', 'handle': handle})['ok'], isFalse);
    for (var i = 0; i < 32; i++) {
      expect(
          call({'op': 'open', 'path': 'hiker://files/test.bin', 'mode': 'r'})[
              'ok'],
          isTrue);
    }
    expect(
        call({'op': 'open', 'path': 'hiker://files/test.bin', 'mode': 'r'})[
            'ok'],
        isFalse);
  });
}
