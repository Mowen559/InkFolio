import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/market/clipboard_import_cooldown.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    await AppDatabase.instance.clearVar('__clipboard_import_cooldown__');
  });

  test('导入后 30 分钟内即使附加不同文字仍命中持久化冷却，超时后自动过期失效', () async {
    final t0 = DateTime(2026, 12, 1, 22, 30, 0);
    await ClipboardImportCooldown.recordImported(
      '云6oooole/xxxxxx/fbeehiaxeh29bpcc\n\n小程序：规则生成器Pro',
      now: t0,
    );

    // 29 分钟后重新复制（哪怕附带了不同文字）仍命中冷却
    final t29 = t0.add(const Duration(minutes: 29));
    expect(
      await ClipboardImportCooldown.isInCooldown('云6oooole/xxxxxx/fbeehiaxeh29bpcc', now: t29),
      isTrue,
    );

    // 31 分钟后自动失效并清理
    final t31 = t0.add(const Duration(minutes: 31));
    expect(
      await ClipboardImportCooldown.isInCooldown('云6oooole/xxxxxx/fbeehiaxeh29bpcc', now: t31),
      isFalse,
    );

    // 未导入过的口令不受影响
    expect(
      await ClipboardImportCooldown.isInCooldown('云6oooole/xxxxxx/other999', now: t29),
      isFalse,
    );
  });
}
