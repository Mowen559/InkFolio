import 'dart:convert';
import 'dart:io';
import 'package:flutter_js/flutter_js.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_micro_kernel_script.dart';
import 'package:deepcloud_mobile/core/engine/shims/java_io_file_shim_script.dart';
import 'package:deepcloud_mobile/core/engine/shims/java_net_nio_shim_script.dart';
import 'package:deepcloud_mobile/core/engine/shims/java_zip_and_nio_shim_script.dart';

void main() {
  test('GZIPOutputStream shim produces real gzip bytes for boxEnvelope payloads', () {
    final jsRuntime = getJavascriptRuntime(xhr: false);
    addTearDown(() {
      try {
        jsRuntime.dispose();
      } catch (_) {}
    });
    final tmpRoot = Directory.systemTemp.createTempSync('gzip_shim_');
    addTearDown(() {
      try {
        tmpRoot.deleteSync(recursive: true);
      } catch (_) {}
    });
    EngineFileSystemBridge.registerChannels(
      jsRuntime,
      ruleFilesDirectory: tmpRoot.path,
      isDisposed: () => false,
    );
    jsRuntime.evaluate(HikerMicroKernelScript.build());
    jsRuntime.evaluate(HikerJavaIoFileShimScript.build());
    jsRuntime.evaluate(JavaNetNioShimScript.build());
    jsRuntime.evaluate(HikerJavaZipAndNioShimScript.build());

    final res = jsRuntime.evaluate('''
      (function() {
        var baos = new java.io.ByteArrayOutputStream();
        var out = new java.util.zip.GZIPOutputStream(baos);
        var text = '{"id":67988,"host":"https://api.example.invalid/","dn":"https://cdn.example.invalid/","token":"abc"}';
        var bytes = [];
        for (var i = 0; i < text.length; i++) bytes.push(text.charCodeAt(i));
        out.write(bytes);
        out.close();
        var gz = baos.toByteArray();
        var head = [];
        for (var k = 0; k < Math.min(4, gz.length); k++) head.push(gz[k] & 255);
        return JSON.stringify({ len: gz.length, b64: _zipBytesToB64(gz), head: head });
      })()
    ''');
    expect(res.isError, isFalse, reason: res.stringResult);
    final data = jsonDecode(res.stringResult) as Map<String, dynamic>;
    expect(data['len'], greaterThan(20));
    expect(data['head'], equals([0x1f, 0x8b, 0x08, 0x00]));
    final gzBytes = base64Decode(data['b64'] as String);
    final decoded = gzip.decode(gzBytes);
    expect(utf8.decode(decoded), contains('"id":67988'));
  });
}
