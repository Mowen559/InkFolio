import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('1. 基础 JavaString / Android Base64 / UUID / StringBuilder', () async {
    final rule = HikerRule(
      id: 'test_java_shims_1',
      title: 'JavaShims基础测试',
      url: 'hiker://empty',
      findRule: 'js:setResult([]);',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    final items = await engine.executeCode('''
      js:
      var d = [];
      var jstr = new java.lang.String("DeepCloud-Hiker");
      var bytes = jstr.getBytes("UTF-8");
      
      var b64 = android.util.Base64.encodeToString(bytes, 2);
      var decodedBytes = android.util.Base64.decode(b64, 0);
      var recoveredStr = new java.lang.String(decodedBytes, "UTF-8");

      var uuid = java.util.UUID.randomUUID().toString();
      var sb = new java.lang.StringBuilder();
      sb.append("Prefix:").append(recoveredStr.toString());

      if (sb.toString() === "Prefix:DeepCloud-Hiker" && uuid.length === 36) {
        d.push({
          title: "JavaShimsPass1",
          url: "hiker://pass1",
          desc: uuid,
          col_type: "movie_3"
        });
      }
      setResult(d);
    ''');

    expect(items.length, equals(1));
    expect(items.first.title, equals('JavaShimsPass1'));
    engine.dispose();
  });

  test('2. 高阶生态对齐: TextUtils, Collections, Arrays, System, IO流, Packages', () async {
    final rule = HikerRule(
      id: 'test_java_shims_2',
      title: 'JavaShims高阶测试',
      url: 'hiker://empty',
      findRule: 'js:setResult([]);',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    final items = await engine.executeCode('''
      js:
      var d = [];

      // 1. URLEncoder & URLDecoder
      var enc = java.net.URLEncoder.encode("海阔视界", "UTF-8");
      var dec = java.net.URLDecoder.decode(enc, "UTF-8");

      // 2. SimpleDateFormat & Date & System
      var sdf = new java.text.SimpleDateFormat("yyyy-MM-dd");
      var dateStr = sdf.format(new java.util.Date());
      var nowMillis = java.lang.System.currentTimeMillis();

      // 3. android.text.TextUtils 准确性
      var emptyCheck1 = android.text.TextUtils.isEmpty("");
      var emptyCheck2 = android.text.TextUtils.isEmpty(null);
      var notEmptyCheck = android.text.TextUtils.isEmpty("hiker");
      var textEquals = android.text.TextUtils.equals("abc", "abc");

      // 4. java.util.Collections & Arrays
      var list = [3, 1, 2];
      java.util.Collections.sort(list);
      var arrStr = java.util.Arrays.toString(list);

      // 5. java.io.ByteArrayOutputStream & ByteArrayInputStream
      var bos = new java.io.ByteArrayOutputStream();
      bos.write([72, 101, 108, 108, 111]);
      var bosStr = bos.toString();

      // 6. Packages 代理与 importClass
      var pString = Packages.java.lang.String;
      var strFromPkg = new pString("from_pkg").toString();

      var success = (dec === "海阔视界") &&
                    (dateStr.length === 10) &&
                    (nowMillis > 0) &&
                    emptyCheck1 &&
                    emptyCheck2 &&
                    !notEmptyCheck &&
                    textEquals &&
                    (arrStr === "[1, 2, 3]") &&
                    (bosStr === "Hello") &&
                    (strFromPkg === "from_pkg");

      if (success) {
        d.push({
          title: "JavaShimsPass2",
          url: "hiker://pass2",
          desc: "All Java/Android shims aligned perfectly",
          col_type: "movie_3"
        });
      }
      setResult(d);
    ''');

    expect(items.length, equals(1));
    expect(items.first.title, equals('JavaShimsPass2'));
    engine.dispose();
  });

  test('3. 桌面端 java.io.File 虚拟路径映射、目录递归遍历与 fileStat 元数据对齐', () async {
    final tempHome = Directory.systemTemp.createTempSync('deepcloud_scan_home_');
    final musicDir = Directory('${tempHome.path}${Platform.pathSeparator}Music')
      ..createSync(recursive: true);
    final nestedDir = Directory('${musicDir.path}${Platform.pathSeparator}Albums')
      ..createSync(recursive: true);
    final downloadsDir = Directory('${tempHome.path}${Platform.pathSeparator}Downloads')
      ..createSync(recursive: true);

    final track1 = File('${musicDir.path}${Platform.pathSeparator}demo1.mp3')
      ..writeAsBytesSync([1, 2, 3, 4, 5]);
    final track2 = File('${nestedDir.path}${Platform.pathSeparator}demo2.flac')
      ..writeAsBytesSync([1, 2, 3, 4, 5, 6, 7]);
    final track3 = File('${downloadsDir.path}${Platform.pathSeparator}dl_song.m4a')
      ..writeAsBytesSync([1, 2, 3]);

    final prevOverride = EngineFileSystemBridge.debugDesktopHomeOverride;
    EngineFileSystemBridge.debugDesktopHomeOverride = tempHome.path;
    try {
      final rule = HikerRule(
        id: 'test_java_file_scan_3',
        title: 'JavaFileScanTest',
        url: 'hiker://empty',
        findRule: 'js:setResult([]);',
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      final items = await engine.executeCode('''
        js:
        var d = [];
        var found = [];
        function walk(dir, dep) {
          if (dep > 4) return;
          var f = new java.io.File(dir);
          if (!f.exists() || !f.isDirectory() || f.isFile()) return;
          var arr = f.listFiles() || [];
          for (var i = 0; i < arr.length; i++) {
            var ch = arr[i];
            if (ch.isDirectory()) {
              walk(ch.getAbsolutePath(), dep + 1);
            } else if (/\\.(mp3|flac|m4a)\$/i.test(ch.getAbsolutePath())) {
              found.push({
                path: ch.getAbsolutePath(),
                name: ch.getName(),
                size: ch.length()
              });
            }
          }
        }
        walk('/storage/emulated/0/音乐', 0);
        walk('/storage/emulated/0/Download', 0);

        var pkgFile = new Packages.java.io.File('/sdcard/Music/demo1.mp3');
        var statOk = pkgFile.exists() && pkgFile.isFile() && !pkgFile.isDirectory() && pkgFile.length() === 5;
        var slashOk = found.every(function(x) { return x.path.indexOf('\\\\') === -1 && x.path.indexOf('/') !== -1; });
        var dlDst = downloadFile('file:///sdcard/Music/demo1.mp3', 'hiker://files/cache/dl_copy.mp3', {});
        var dlOk = dlDst === 'hiker://files/cache/dl_copy.mp3' && fileExist('hiker://files/cache/dl_copy.mp3');

        if (statOk && slashOk && dlOk && found.length === 3) {
          for (var j = 0; j < found.length; j++) {
            d.push({
              title: found[j].name + ':' + found[j].size,
              url: 'file://' + found[j].path,
              col_type: 'text_1'
            });
          }
        }
        setResult(d);
      ''');

      expect(items.length, equals(3));
      final titles = items.map((e) => e.title).toSet();
      expect(titles, containsAll(['demo1.mp3:5', 'demo2.flac:7', 'dl_song.m4a:3']));
      expect(track1.existsSync(), isTrue);
      expect(track2.existsSync(), isTrue);
      expect(track3.existsSync(), isTrue);
      engine.dispose();
    } finally {
      EngineFileSystemBridge.debugDesktopHomeOverride = prevOverride;
      if (tempHome.existsSync()) {
        tempHome.deleteSync(recursive: true);
      }
    }
  });

  test('4. Android MediaStore.Audio.Media + getContext().getContentResolver().query Cursor 桥接', () async {
    final rule = HikerRule(
      id: 'test_mediastore_audio_4',
      title: 'MediaStoreAudioTest',
      url: 'hiker://empty',
      findRule: 'js:setResult([]);',
    );
    final capturedUris = <String>[];
    final engine = HikerJsEngine(
      rule: rule,
      mediaStoreAudioHandler: (uri) {
        capturedUris.add(uri);
        return [
          {
            '_data': '/storage/emulated/0/Music/night.mp3',
            '_size': 4096000,
            '_display_name': 'night.mp3',
            'title': 'Night',
            'artist': 'DeepCloud',
          },
          {
            '_data': '/storage/emulated/0/Download/lossless.flac',
            '_size': 28311552,
            '_display_name': 'lossless.flac',
            'title': 'Lossless',
            'artist': 'Studio',
          },
        ];
      },
    );
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    final items = await engine.executeCode('''
      js:
      var d = [];
      var ctx = typeof getContext === 'function' ? getContext() : context;
      var uri = android.provider.MediaStore.Audio.Media.EXTERNAL_CONTENT_URI;
      var pkgUri = Packages.android.provider.MediaStore.Audio.Media.EXTERNAL_CONTENT_URI;
      var cur = ctx.getContentResolver().query(uri, ['_data', '_size', '_display_name'], null, null, null);
      if (uri === pkgUri && cur && cur.getCount() === 2) {
        var nameIdx = cur.getColumnIndex('_display_name');
        while (cur.moveToNext()) {
          d.push({
            title: cur.getString(nameIdx) + ':' + cur.getString(1),
            url: 'file://' + cur.getString(0),
            desc: String(cur.getLong(1)),
            col_type: 'text_1'
          });
        }
        cur.close();
      }
      setResult(d);
    ''');

    expect(capturedUris, contains('content://media/external/audio/media'));
    expect(items.length, equals(2));
    expect(items[0].title, equals('night.mp3:4096000'));
    expect(items[0].url, equals('file:///storage/emulated/0/Music/night.mp3'));
    expect(items[1].title, equals('lossless.flac:28311552'));
    engine.dispose();
  });

  test('5. ByteBuffer + ByteArrayOutputStream + java.lang.String + java.net.URL 二进制 POST', () async {
    final rule = HikerRule(
      id: 'test_java_net_nio_5',
      title: 'JavaNetNioTest',
      url: 'hiker://empty',
      findRule: 'js:setResult([]);',
    );
    Map<String, dynamic>? capturedReq;
    final engine = HikerJsEngine(
      rule: rule,
      httpFetchSync: (req) {
        capturedReq = req;
        // 返回含非UTF-8字节的二进制响应 (0x08, 0x96, 0x01) + UTF-8 'OK' (0x4f, 0x4b)
        return jsonEncode({
          'statusCode': 200,
          'code': 200,
          'headers': {'date': 'Mon, 07 Dec 2026 08:00:00 GMT'},
          'body': '0896014f4b',
          'url': req['url'],
        });
      },
    );
    await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

    final items = await engine.executeCode('''
      js:
      var buf = java.nio.ByteBuffer.allocate(4).array();
      buf[0] = 1; buf[1] = -1; buf[2] = 0x41; buf[3] = 0x42;
      var bos = new java.io.ByteArrayOutputStream();
      bos.write(buf, 0, buf.length);
      var utf8Bytes = new java.lang.String('河豚').getBytes('UTF-8');
      bos.write(utf8Bytes, 0, utf8Bytes.length);
      var decoded = '' + new java.lang.String(utf8Bytes, 'UTF-8');
      var body = bos.toByteArray();

      var conn = new java.net.URL('https://example.com/api/proto').openConnection();
      conn.setRequestMethod('POST');
      conn.setUseCaches(false);
      conn.setDoOutput(true);
      conn.setRequestProperty('Content-Type', 'application/x-protobuf');
      var os = conn.getOutputStream();
      os.write(body, 0, body.length);
      os.flush();
      os.close();

      var code = conn.getResponseCode();
      var dt = conn.getDate();
      var is = conn.getInputStream();
      var out = new java.io.ByteArrayOutputStream();
      var rbuf = java.nio.ByteBuffer.allocate(8).array();
      while (true) {
        var n = is.read(rbuf);
        if (n <= 0) break;
        out.write(rbuf, 0, n);
      }
      is.close();
      var respBytes = out.toByteArray();
      setResult([{
        title: decoded + '|' + code + '|' + (dt > 0 ? 'DATE_OK' : 'NO_DATE') + '|' + respBytes.length + '|' + (respBytes[1] & 0xff),
        url: 'hiker://empty',
        col_type: 'text_1'
      }]);
    ''');

    expect(capturedReq, isNotNull);
    expect(capturedReq!['method'], equals('POST'));
    expect(capturedReq!['toHex'], isTrue);
    expect(capturedReq!['bodyBase64'], isNotEmpty);
    expect(items.length, equals(1));
    expect(items[0].title, equals('河豚|200|DATE_OK|5|150'));
    engine.dispose();
  });
}
