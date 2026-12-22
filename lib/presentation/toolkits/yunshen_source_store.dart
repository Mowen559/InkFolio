import 'package:flutter/foundation.dart';
import '../../core/toolkits/file_json_source_adapter.dart';

/// 云深（rule-yunshen）沙箱搜源规则薄门面（内部委托通用 FileJsonSourceStoreAdapter）
class YunshenSourceStore {
  YunshenSourceStore._();

  static const String virtualPath = 'hiker://files/rules/LoyDgIk/aliSimpleRules.json';

  static const FileJsonSourceAdapterConfig config = FileJsonSourceAdapterConfig(
    id: 'yunshen-ali-simple-rules',
    filePath: virtualPath,
    subtitle: '网盘搜源',
    description: '直连读写云深专用搜源配置 aliSimpleRules.json',
    fields: FileJsonSourceFieldMapping(
      nameKey: 'name',
      urlKey: 'basicUrl',
      disabledKey: 'forbidden',
    ),
  );

  @visibleForTesting
  static String? testRuleFilesDirOverride;

  /// 供同包源管理工作区读取的沙箱目录覆写（生产环境恒为 null）
  static String? get ruleFilesDirOverride => testRuleFilesDirOverride;

  static FileJsonSourceStoreAdapter get _adapter => FileJsonSourceStoreAdapter(
        config: config,
        ruleFilesDirectoryOverride: testRuleFilesDirOverride,
        ruleTitle: '云深',
      );

  static Future<List<Map<String, dynamic>>> loadRules() => _adapter.loadItems();

  static Future<void> toggleRule(String name, bool enabled) => _adapter.toggleItem(name, enabled);

  static Future<void> pinRule(String name) => _adapter.pinItem(name);

  static Future<void> deleteRule(String name) => _adapter.deleteItem(name);

  static Future<void> batchToggle(bool enableAll) => _adapter.batchToggle(enableAll);

  static Future<int> importRawJson(String rawJson) => _adapter.importRawJson(rawJson);
}
