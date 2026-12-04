import 'dart:io';
import 'package:deepcloud_mobile/core/logging/error_log_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('ErrorLogService', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('dc_flutter_errlog_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('writes daily error-only logs, purges expired logs, and clears logs', () async {
      final logsDir = Directory(p.join(tempDir.path, 'logs'))..createSync(recursive: true);
      final expired = File(p.join(logsDir.path, 'error-2020-01-01.log'))..writeAsStringSync('old\n');
      expired.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 10)));

      final svc = ErrorLogService.instance;
      await svc.init(baseDirOverride: tempDir, retentionDays: 7);
      expect(expired.existsSync(), isFalse);

      // 普通信息不应写入错误日志
      svc.captureDebugPrint('[HomePage] 规则执行成功完成，渲染 41 个条目');
      expect((await svc.getStats()).fileCount, 0);

      // 错误级日志应按天写入
      svc.captureDebugPrint('[CloudAuthService] 自动刷新令牌跳过: DioException errno = 1225');
      svc.logError('explicit error', StateError('boom'));
      final stats = await svc.getStats();
      expect(stats.fileCount, 1);
      expect(stats.totalBytes, greaterThan(0));

      final dailyContent = File(svc.getDailyLogFilePath()!).readAsStringSync();
      expect(dailyContent, contains('DioException'));
      expect(dailyContent, contains('explicit error'));

      final cleared = await svc.clearLogs();
      expect(cleared.count, 1);
      expect(cleared.freedBytes, greaterThan(0));
      expect((await svc.getStats()).fileCount, 0);
    });
  });
}
