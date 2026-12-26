import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/toolkits/file_json_source_adapter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('file_json_adapter_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('FileJsonSourceAdapterConfig 安全校验', () {
    test('拒绝非 hiker://files/ 协议及路径穿越片段', () {
      expect(FileJsonSourceAdapterConfig.isSafeHikerPath('/etc/passwd'), isFalse);
      expect(FileJsonSourceAdapterConfig.isSafeHikerPath('hiker://files/../secret.json'), isFalse);
      expect(FileJsonSourceAdapterConfig.isSafeHikerPath('hiker://files/rules/a\\..\\b.json'), isFalse);
      expect(FileJsonSourceAdapterConfig.isSafeHikerPath('hiker://files/'), isFalse);
      expect(FileJsonSourceAdapterConfig.isSafeHikerPath('hiker://files/rules/Src/Juyue/jiekou.json'), isTrue);

      final invalid = FileJsonSourceAdapterConfig.tryParse({
        'id': 'bad',
        'filePath': 'hiker://files/../../evil.json',
      });
      expect(invalid, isNull);
    });
  });

  group('FileJsonSourceStoreAdapter 通用读写与无损字段保留', () {
    test('兼容云深 forbidden 反向开关模型并保留未知字段', () async {
      const cfg = FileJsonSourceAdapterConfig(
        id: 'yunshen-test',
        filePath: 'hiker://files/rules/LoyDgIk/aliSimpleRules.json',
        fields: FileJsonSourceFieldMapping(
          nameKey: 'name',
          urlKey: 'basicUrl',
          disabledKey: 'forbidden',
        ),
      );
      final adapter = FileJsonSourceStoreAdapter(
        config: cfg,
        ruleFilesDirectoryOverride: tempDir.path,
      );

      final added = await adapter.importRawJson(jsonEncode([
        {'name': '源A', 'basicUrl': 'https://a.example', 'customMeta': {'k': 1}},
        {'name': '源B', 'basicUrl': 'https://b.example', 'extraFlag': true},
      ]));
      expect(added, 2);
      expect(await adapter.exists(), isTrue);

      await adapter.toggleItem('源A', false);
      await adapter.pinItem('源B');

      final items = await adapter.loadItems();
      expect(items.length, 2);
      expect(items[0]['name'], '源B');
      expect(items[0]['forbidden'], isFalse);
      expect(items[0]['extraFlag'], isTrue);
      expect(items[1]['name'], '源A');
      expect(items[1]['forbidden'], isTrue);
      expect((items[1]['customMeta'] as Map)['k'], 1);

      await adapter.deleteItem('源A');
      expect((await adapter.loadItems()).map((e) => e['name']).toList(), ['源B']);
    });

    test('兼容聚阅 jiekou.json 镜像写入、idKey 与未知私有字段保留', () async {
      final cfg = FileJsonSourceAdapterConfig.tryParse({
        'id': 'juyue-jiekou',
        'filePath': 'hiker://files/rules/Src/Juyue/jiekou.json',
        'mirrorPaths': ['hiker://files/rules/Src/Ju/jiekou.json'],
        'fields': {
          'idKey': 'id',
          'nameKey': 'name',
          'urlKey': 'url',
          'groupKey': 'type',
          'disabledKey': 'forbidden',
        },
        'syncVars': [
          {'op': 'putContent', 'key': 'storage0:my:{title}:jkdatalist'},
          {'op': 'putTimestamp', 'key': 'my:{title}:切源时间'},
          {'op': 'delete', 'key': 'storage0:my:{title}:SrcJu_nosousuolist'},
        ],
      })!;

      final adapter = FileJsonSourceStoreAdapter(
        config: cfg,
        ruleFilesDirectoryOverride: tempDir.path,
        ruleTitle: '聚阅',
      );

      await adapter.importRawJson(jsonEncode([
        {'id': 'j1', 'name': '接口一', 'url': 'hiker://files/j1.txt', 'type': '影视', 'ilk': '3', 'extstr': 'SECRET_CODE'},
        {'id': 'j2', 'name': '接口二', 'url': 'https://j2.example', 'type': '综合', 'ilk': '1'},
      ]));

      await adapter.toggleItem('j1', false);
      final items = await adapter.loadItems();
      expect(items[0]['forbidden'], isTrue);
      expect(items[0]['ilk'], '3');
      expect(items[0]['extstr'], 'SECRET_CODE');

      final mirrorFile = File('${tempDir.path}/rules/Src/Ju/jiekou.json');
      expect(await mirrorFile.exists(), isTrue);
      final mirrorDecoded = jsonDecode(await mirrorFile.readAsString()) as List;
      expect(mirrorDecoded.length, 2);
      expect((mirrorDecoded[0] as Map)['forbidden'], isTrue);
      expect((mirrorDecoded[0] as Map)['extstr'], 'SECRET_CODE');
    });

    test('支持嵌套 listPath 并保留顶层兄弟字段', () async {
      const cfg = FileJsonSourceAdapterConfig(
        id: 'nested-test',
        filePath: 'hiker://files/rules/nested/sources.json',
        listPath: 'data.list',
        fields: FileJsonSourceFieldMapping(nameKey: 'title', enabledKey: 'enabled'),
      );
      final target = File('${tempDir.path}/rules/nested/sources.json');
      await target.parent.create(recursive: true);
      await target.writeAsString(jsonEncode({
        'version': 7,
        'data': {
          'note': 'keep-me',
          'list': [
            {'title': '条目1', 'enabled': true, 'raw': 42},
          ],
        },
      }));

      final adapter = FileJsonSourceStoreAdapter(
        config: cfg,
        ruleFilesDirectoryOverride: tempDir.path,
      );
      await adapter.toggleItem('条目1', false);

      final updated = jsonDecode(await target.readAsString()) as Map<String, dynamic>;
      expect(updated['version'], 7);
      final data = updated['data'] as Map<String, dynamic>;
      expect(data['note'], 'keep-me');
      final list = data['list'] as List;
      expect((list[0] as Map)['enabled'], isFalse);
      expect((list[0] as Map)['raw'], 42);
    });
  });
}
