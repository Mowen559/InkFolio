import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/rules/secret_space_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/col_type_smoke_preview_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SecretSpaceService & Neutral ColType Smoke', () {
    late Directory tmpDir;

    setUp(() async {
      tmpDir = Directory.systemTemp.createTempSync('secret_space_test_');
      await SecretSpaceService.instance.clearSecretSpace(storageDirOverride: tmpDir.path);
    });

    tearDown(() {
      if (tmpDir.existsSync()) {
        tmpDir.deleteSync(recursive: true);
      }
    });

    test('should lock, hide secret rules, and unlock with correct passcode', () async {
      final svc = SecretSpaceService.instance;
      expect(await svc.setupPasscode('2580'), isTrue);
      expect(svc.hasPasscode, isTrue);
      expect(svc.isLocked, isFalse);

      await svc.markRuleSecret('PrivateRule', true);
      svc.lock();
      expect(svc.isLocked, isTrue);

      final rules = <HikerRule>[
        HikerRule(id: 'r1', title: 'PublicRule', url: 'https://example.org/a'),
        HikerRule(id: 'r2', title: 'PrivateRule', url: 'https://example.org/b'),
        HikerRule(id: 'r3', title: 'GroupPrivate', url: 'https://example.org/c', group: '秘密空间'),
      ];

      final visibleWhenLocked = svc.filterVisibleRules(rules);
      expect(visibleWhenLocked.map((r) => r.title).toList(), ['PublicRule']);

      expect(await svc.unlock('9999'), isFalse);
      expect(svc.isLocked, isTrue);

      expect(await svc.unlock('2580'), isTrue);
      expect(svc.filterVisibleRules(rules).length, 3);
    });

    test('should generate 56 neutral standard col_types without business code', () {
      expect(standardHikerColTypes.length, 56);
      final items = buildNeutralColTypeSmokeItems();
      expect(items.length, 56);
      expect(items.every((e) => e['url'] == 'hiker://empty'), isTrue);
    });
  });
}
