import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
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
}
