import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:deepcloud_mobile/core/toolkits/pc_jar_cache_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_models.dart';

void main() {
  test('showDownloadControls stays true when partial install has missingItems', () {
    const partial = RuntimeEnvItem(
      id: 'java',
      name: 'Java / Jar 运行时',
      category: '外部按需依赖',
      available: true,
      requiredFor: 'TVBox',
      canUninstall: true,
      canDownloadLocal: true,
      missingItems: ['tvbox-runtime-deps-jvm(公共库)'],
    );
    final jsonPartial = partial.toJson();
    expect(jsonPartial['showDownloadControls'], isTrue);
    expect(jsonPartial['showLocalImport'], isTrue);

    const complete = RuntimeEnvItem(
      id: 'java',
      name: 'Java / Jar 运行时',
      category: '外部按需依赖',
      available: true,
      requiredFor: 'TVBox',
      canUninstall: true,
      canDownloadLocal: true,
      missingItems: [],
    );
    final jsonComplete = complete.toJson();
    expect(jsonComplete['showDownloadControls'], isFalse);
    expect(jsonComplete['showLocalImport'], isFalse);
  });

  test('PcJarCacheHelper does not permanently cache null probe results', () async {
    PcJarCacheHelper.invalidateAll();
    var calls = 0;
    final tmp = await Directory.systemTemp.createTemp('pc_jar_cache_test_');
    try {
      final jar = File(p.join(tmp.path, 'tvbox-runtime-deps-jvm.jar'));
      final first = await PcJarCacheHelper.cachedDeps(() async {
        calls++;
        return jar.existsSync() ? jar.path : null;
      });
      expect(first, isNull);
      expect(calls, 1);

      await jar.writeAsBytes([1, 2, 3, 4]);
      final second = await PcJarCacheHelper.cachedDeps(() async {
        calls++;
        return jar.existsSync() ? jar.path : null;
      });
      expect(second, jar.path);
      expect(calls, 2);

      // 命中后应直接返回缓存
      final third = await PcJarCacheHelper.cachedDeps(() async {
        calls++;
        return jar.path;
      });
      expect(third, jar.path);
      expect(calls, 2);
    } finally {
      PcJarCacheHelper.invalidateAll();
      await tmp.delete(recursive: true);
    }
  });
}
