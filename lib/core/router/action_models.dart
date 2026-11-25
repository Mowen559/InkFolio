import 'parser/hiker_action_models.dart';
export 'parser/hiker_action_models.dart';

/// 下拉选择结果数据模型
class HikerSelectResult {
  final String value;
  final int index;
  final String? title;

  const HikerSelectResult({
    required this.value,
    required this.index,
    this.title,
  });

  String get effectiveTitle => title ?? value;
}

// 统一去品牌化泛型别名 (供未来通用多规则引擎平滑过渡)
typedef UrlWithHeaders = HikerUrlWithHeaders;
typedef PlaybackEntry = HikerPlaybackEntry;
typedef ActionKind = HikerActionKind;
typedef ScriptAction = HikerScriptAction;
typedef RuleNavAction = HikerRuleNavAction;
typedef NavKind = HikerNavKind;
typedef NavigationAction = HikerNavigation;
typedef SelectResult = HikerSelectResult;
