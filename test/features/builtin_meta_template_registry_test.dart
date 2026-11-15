import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/builtin_meta_templates.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BuiltinMetaTemplateRegistry 单元测试', () {
    test('正确载入 moban_q.json 并支持 0ms 检索核心 micro-pages', () async {
      final registry = BuiltinMetaTemplateRegistry.instance;
      
      // 测试环境下使用本地文件初始化
      final assetPath = File('assets/rules/moban_q.json').existsSync()
          ? 'assets/rules/moban_q.json'
          : (File('deepcloud-mobile/assets/rules/moban_q.json').existsSync()
              ? 'deepcloud-mobile/assets/rules/moban_q.json'
              : 'test/moban_q_dump.json');
      
      await registry.ensureInitialized(assetPath: assetPath);

      expect(registry.isInitialized, isTrue);
      expect(registry.isBuiltinTemplate('模板·Q'), isTrue);

      final rule = registry.findTemplate('模板·Q');
      expect(rule, isNotNull);
      expect(rule!.title, equals('模板·Q'));

      // 验证核心 micro-pages 检索
      final autoCode = registry.findPageCode('模板·Q', 'auto');
      expect(autoCode, isNotNull);
      expect(autoCode!.length, greaterThan(1000));
      expect(autoCode, contains('autoPage'));

      final dtfl2Code = registry.findPageCode('模板·Q', 'dtfl2');
      expect(dtfl2Code, isNotNull);
      expect(dtfl2Code, contains('run'));

      final mappingCode = registry.findPageCode('模板·Q', 'Mapping');
      expect(mappingCode, isNotNull);
      expect(mappingCode, contains('module-items'));

      final domainCode = registry.findPageCode('模板·Q', 'domain');
      expect(domainCode, isNotNull);

      final verifyCode = registry.findPageCode('模板·Q', 'verify');
      expect(verifyCode, isNotNull);

      final zblinkCode = registry.findPageCode('模板·Q', 'zblink');
      expect(zblinkCode, isNotNull);

      // 验证带 # 和不带 # 的容错检索
      final hashAuto = registry.findPageCode('模板·Q', '#auto');
      expect(hashAuto, equals(autoCode));

      final pageObj = registry.findPageObject('模板·Q', 'auto');
      expect(pageObj, isNotNull);
      expect(pageObj!['path'], equals('auto'));
      expect(pageObj['rule'], equals(autoCode));
    });
  });
}
