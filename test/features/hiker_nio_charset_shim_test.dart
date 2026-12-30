import 'dart:convert';

import 'package:deepcloud_mobile/core/engine/sandbox/sandbox_runtime_shims.dart';
import 'package:deepcloud_mobile/core/network/response_charset_decoder.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('java.lang.String：跨 realm 字节判定 + charset 分派（ISO-8859-1 / UTF-16LE / GBK 原生通道）', () async {
    final rt = getJavascriptRuntime(xhr: false);
    addTearDown(() => rt.dispose());
    rt.evaluate('var global = globalThis; var window = globalThis;');
    rt.onMessage('__native_log', (_) => '');
    rt.onMessage('__native_toast', (_) => '');
    rt.onMessage('__native_showLoading', (_) => '');
    rt.onMessage('__native_hideLoading', (_) => '');
    rt.onMessage('__native_decode_charset', (dynamic args) {
      final map = args is Map
          ? Map<String, dynamic>.from(args)
          : (jsonDecode(args.toString()) as Map<String, dynamic>);
      final bytes = base64Decode(map['data'].toString());
      return ResponseCharsetDecoder.decodeBytes(
        bytes,
        explicitCharset: map['charset']?.toString(),
      );
    });

    rt.evaluate('(function(global){\n${SandboxRuntimeShims.build()}\n})(globalThis);');

    final res = rt.evaluate('''
      (function() {
        function toObj(arr) {
          var o = {};
          for (var i = 0; i < arr.length; i++) o[i] = arr[i] > 127 ? arr[i] - 256 : arr[i];
          o.length = arr.length;
          o[Symbol.toStringTag] = 'Uint8Array';
          return o;
        }
        // 模拟跨 realm 返回的 TypedArray：instanceof Uint8Array 为 false
        var crossRealmOk = !(toObj([1]) instanceof Uint8Array);
        var ascii = String(new java.lang.String(toObj([72, 105])));
        // GBK "你好" = C4 E3 BA C3（走 __native_decode_charset → Dart fast_gbk）
        var gbk = String(new java.lang.String(toObj([0xC4, 0xE3, 0xBA, 0xC3]), 'GBK'));
        // ISO-8859-1：0xE9 = é
        var latin = String(new java.lang.String(toObj([0x41, 0xE9, 0x42]), 'ISO-8859-1'));
        // UTF-16LE "AB" = 41 00 42 00
        var utf16le = String(new java.lang.String(toObj([0x41, 0x00, 0x42, 0x00]), 'UTF-16LE'));
        // 静态调用 java.lang.String(bytes, 'GBK') 同样按 charset 解码
        var gbkStatic = String(java.lang.String(toObj([0xBA, 0xC3]), 'GBK'));
        return JSON.stringify({
          crossRealmOk: crossRealmOk,
          ascii: ascii,
          gbk: gbk,
          latin: latin,
          utf16le: utf16le,
          gbkStatic: gbkStatic
        });
      })();
    ''');

    expect(res.isError, isFalse, reason: res.stringResult);
    final m = jsonDecode(res.stringResult) as Map<String, dynamic>;
    expect(m['crossRealmOk'], isTrue);
    expect(m['ascii'], 'Hi');
    expect(m['gbk'], '你好');
    expect(m['latin'], 'AéB');
    expect(m['utf16le'], 'AB');
    expect(m['gbkStatic'], '好');
  });
}
