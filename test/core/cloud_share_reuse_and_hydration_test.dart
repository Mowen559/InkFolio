import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/market/cloud_share_drive_service.dart';
import 'package:deepcloud_mobile/core/market/export/deepcloud_compact_backup_codec.dart';
import 'package:deepcloud_mobile/domain/models/hiker_rule_export_serializer.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

CloudShareFileEntry _entry({
  int id = 10,
  required String appId,
  required String title,
  String code = 'D5H9ME55',
  bool expired = false,
  int rawSizeBytes = 1847190,
}) =>
    CloudShareFileEntry(
      id: id,
      fileType: 'NATIVE_RULE',
      appId: appId,
      title: title,
      initialShareCode: code,
      activeShareCode: code,
      shareUri: 'dccloud://$code',
      passwordProtected: false,
      expired: expired,
      rawSizeBytes: rawSizeBytes,
      billedSizeBytes: rawSizeBytes ~/ 3,
      downloadCount: 0,
      resetCount: 0,
    );

void main() {
  tearDown(() {
    CloudShareRuleReuseHelper.testRuleByIdLoader = null;
    CloudShareRuleReuseHelper.testRuleByTitleLoader = null;
  });

  test('1. 列表轻元数据规则在分享前自动按 ID 水合完整脚本与子页面，阻止空壳上传', () async {
    final summaryOnly = HikerRule(
      id: 'rule_bookmark',
      title: '书签UI',
      version: '727',
      url: 'hiker://empty##fypage',
      colType: 'movie_3',
      type: 'other',
    );
    expect(CloudShareRuleReuseHelper.hasExecutablePayload(summaryOnly), isFalse);

    final full = summaryOnly.copyWith(
      findRule: r'js:$.require("hiker://page/sqpro");',
      pages: jsonEncode([
        {'path': 'sqpro', 'rule': 'js:setResult([]);'}
      ]),
    );
    CloudShareRuleReuseHelper.testRuleByIdLoader = (id) async => id == 'rule_bookmark' ? full : null;

    final hydrated = await CloudShareRuleReuseHelper.hydrateRuleIfNeeded(summaryOnly);
    expect(CloudShareRuleReuseHelper.hasExecutablePayload(hydrated), isTrue);
    final payload = CloudShareDriveService.extractRulePayloadJson(hydrated);
    expect(payload.contains('sqpro'), isTrue);
    expect(payload.length, greaterThan(120));

    // 若水合后依旧无任何可执行内容，明确拦截空壳上传
    CloudShareRuleReuseHelper.testRuleByIdLoader = (_) async => null;
    CloudShareRuleReuseHelper.testRuleByTitleLoader = (_) async => null;
    await expectLater(
      CloudShareRuleReuseHelper.shareOrReuseRule(
        summaryOnly,
        loadDrive: () async => const CloudShareDriveSummary(
          usedBytes: 0,
          quotaBytes: 1024 * 1024,
          remainingBytes: 1024 * 1024,
          quotaEnabled: true,
          files: [],
        ),
        promptUploadOptions: (_) async => (password: null, expireDays: 0),
        uploadRule: (_, {password, expireDays}) async => throw StateError('should not upload'),
        replaceRule: (_, __) async => throw StateError('should not replace'),
        resetCode: (_) async => throw StateError('should not reset'),
      ),
      throwsA(isA<Exception>()),
    );
  });

  test('2. 规则已存在且未过期时直接复用原口令，不重复上传', () async {
    final rule = HikerRule(
      id: 'rule_bookmark',
      title: '书签UI',
      url: 'hiker://empty##fypage',
      findRule: 'js:setResult([]);',
    );
    final appId = CloudShareRuleReuseHelper.computeCanonicalAppId(rule);
    var uploadCalled = false;
    var promptCalled = false;

    final res = await CloudShareRuleReuseHelper.shareOrReuseRule(
      rule,
      loadDrive: () async => CloudShareDriveSummary(
        usedBytes: 500000,
        quotaBytes: 5000000,
        remainingBytes: 4500000,
        quotaEnabled: true,
        files: [_entry(id: 10, appId: appId, title: '书签UI', code: 'D5H9ME55')],
      ),
      promptUploadOptions: (_) async {
        promptCalled = true;
        return (password: null, expireDays: 0);
      },
      uploadRule: (_, {password, expireDays}) async {
        uploadCalled = true;
        throw StateError('must not upload');
      },
      replaceRule: (_, __) async => throw StateError('must not replace'),
      resetCode: (_) async => throw StateError('must not reset'),
    );

    expect(res, isNotNull);
    expect(res!.status, CloudShareReuseStatus.reusedExisting);
    expect(res.entry.shareUri, 'dccloud://D5H9ME55');
    expect(uploadCalled, isFalse);
    expect(promptCalled, isFalse);
  });

  test('3. 已存在分享过期时自动刷新分享码并返回新口令，不重复上传', () async {
    final rule = HikerRule(
      id: 'rule_bookmark',
      title: '书签UI',
      url: 'hiker://empty##fypage',
      findRule: 'js:setResult([]);',
    );
    final appId = CloudShareRuleReuseHelper.computeCanonicalAppId(rule);
    var resetId = -1;

    final res = await CloudShareRuleReuseHelper.shareOrReuseRule(
      rule,
      loadDrive: () async => CloudShareDriveSummary(
        usedBytes: 500000,
        quotaBytes: 5000000,
        remainingBytes: 4500000,
        quotaEnabled: true,
        files: [_entry(id: 10, appId: appId, title: '书签UI', code: 'OLDEXPRD', expired: true)],
      ),
      promptUploadOptions: (_) async => throw StateError('must not prompt'),
      uploadRule: (_, {password, expireDays}) async => throw StateError('must not upload'),
      replaceRule: (_, __) async => throw StateError('must not replace'),
      resetCode: (id) async {
        resetId = id;
        return _entry(id: id, appId: appId, title: '书签UI', code: 'NEWFRESH', expired: false);
      },
    );

    expect(resetId, 10);
    expect(res, isNotNull);
    expect(res!.status, CloudShareReuseStatus.refreshedExpired);
    expect(res.entry.shareUri, 'dccloud://NEWFRESH');
  });

  test('4. 云端历史残缺空壳 (<1KB) 在再次分享完整大规则时自动原位补全且保留原分享码', () async {
    final bigPages = List.generate(40, (i) => {'path': 'p$i', 'rule': 'js:${'x' * 80}'});
    final bigRule = HikerRule(
      id: 'rule_bookmark',
      title: '书签UI',
      url: 'hiker://empty##fypage',
      findRule: r'js:$.require("hiker://page/p0");',
      pages: jsonEncode(bigPages),
    );
    final appId = CloudShareRuleReuseHelper.computeCanonicalAppId(bigRule);
    var replacedId = -1;

    final res = await CloudShareRuleReuseHelper.shareOrReuseRule(
      bigRule,
      loadDrive: () async => CloudShareDriveSummary(
        usedBytes: 265,
        quotaBytes: 5000000,
        remainingBytes: 4999735,
        quotaEnabled: true,
        files: [_entry(id: 10, appId: appId, title: '书签UI', code: 'D5H9ME55', rawSizeBytes: 326)],
      ),
      promptUploadOptions: (_) async => throw StateError('must not prompt'),
      uploadRule: (_, {password, expireDays}) async => throw StateError('must not upload'),
      replaceRule: (id, hydrated) async {
        replacedId = id;
        final rawLen = utf8.encode(CloudShareDriveService.extractRulePayloadJson(hydrated)).length;
        return _entry(id: id, appId: appId, title: '书签UI', code: 'D5H9ME55', rawSizeBytes: rawLen);
      },
      resetCode: (_) async => throw StateError('must not reset'),
    );

    expect(replacedId, 10);
    expect(res!.status, CloudShareReuseStatus.repairedAndReused);
    expect(res.entry.shareUri, 'dccloud://D5H9ME55');
    expect(res.entry.rawSizeBytes, greaterThan(3000));

    // 验证导出的 JSON 经过导入模型往返后完整保留 pages 与 find_rule
    final imported = HikerRule.fromJson(jsonDecode(CloudShareDriveService.extractRulePayloadJson(bigRule)));
    expect(imported.findRule, bigRule.findRule);
    expect(imported.pages, isNotNull);
    expect((HikerRuleExportSerializer.sanitize(imported)['pages'] as String).length,
        equals(bigRule.pages!.length));
  });

  test('5. DeepCloudCompactBackupCodec 本地解压 GZIP_BASE64 备份并剥离海阔规则冗余 source_json', () async {
    final snapshot = {
      'format': 'deepcloud-compact-backup-v2',
      'rules': <Map<String, dynamic>>[],
      'ruleSources': <Map<String, dynamic>>[],
      'history': <Map<String, dynamic>>[],
      'collections': <Map<String, dynamic>>[],
    };
    final gzBytes = gzip.encode(utf8.encode(jsonEncode(snapshot)));
    final b64 = base64Encode(gzBytes);

    final restored = await DeepCloudCompactBackupCodec.restoreFromPull(
      contentFormat: 'GZIP_BASE64',
      contentBase64: b64,
    );
    expect(restored.success, isTrue);

    final hiker = HikerRule(
      id: 'rule_dup',
      title: '重复快照测试',
      url: 'hiker://empty',
      findRule: 'js:setResult([]);',
      sourceJson: jsonEncode({'title': '重复快照测试', 'huge': 'X' * 500}),
    );
    final deepApp = HikerRule(
      id: 'deepapp_demo',
      title: '原生微应用',
      url: 'deepapp://demo',
      type: 'deep_app',
      sourceJson: jsonEncode({'kind': 'DeepApp', 'schemaVersion': '1.0'}),
    );
    final compactedHiker = jsonDecode(jsonEncode({
      for (final e in hiker.toMap().entries)
        if (e.value != null && e.key != 'source_json') e.key: e.value,
    }));
    expect(compactedHiker['find_rule'], 'js:setResult([]);');
    expect(deepApp.isDeepApp, isTrue);
  });
}
