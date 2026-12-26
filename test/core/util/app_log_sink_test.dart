import 'dart:io';

import 'package:deepcloud_mobile/core/util/app_log_sink.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;

  String logPathIn(Directory dir) {
    final now = DateTime.now();
    final name = 'error-${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}.log';
    return '${dir.path}${Platform.pathSeparator}$name';
  }

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('app_log_sink_test_');
    AppLogSink.setDirForTest(tempDir.path);
  });

  tearDown(() {
    AppLogSink.setDirForTest(null);
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('20 个并发 write 逐条落盘，不丢行、不互相覆盖', () async {
    const total = 20;
    final futures = <Future<void>>[];
    for (var i = 0; i < total; i++) {
      // 还原实测被截断的长行形态：尾部带函数类型描述，头部带 keys= 列表
      futures.add(AppLogSink.write(
        '__native_log',
        '[Crypto] module self-check ok: keys=Data,Digest,AES,DES,DESede seq=$i Data.parseUTF8=function AES.decrypt=function',
      ));
    }
    await Future.wait(futures);
    await AppLogSink.flushForTest();

    final file = File(logPathIn(tempDir));
    expect(file.existsSync(), isTrue, reason: '日志文件应已创建');
    final lines = file.readAsLinesSync();
    expect(lines.length, total, reason: '20 条应完整落盘，无丢行无覆盖');

    for (var i = 0; i < total; i++) {
      final matched = lines.where((l) => l.contains('seq=$i ')).toList();
      expect(matched.length, 1, reason: 'seq=$i 应恰好出现一行');
      final line = matched.first;
      expect(line.startsWith('['), isTrue, reason: 'seq=$i 行首时间戳不能被截断');
      expect(line, contains('__native_log'));
      expect(
        line,
        endsWith('[Crypto] module self-check ok: keys=Data,Digest,AES,DES,DESede seq=$i Data.parseUTF8=function AES.decrypt=function'),
        reason: 'seq=$i 行尾不能被截断',
      );
    }
  });
}
