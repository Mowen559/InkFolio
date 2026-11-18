import 'sandbox_context_script.dart';
import 'sandbox_ui_actions_script.dart';

export 'sandbox_context_script.dart';
export 'sandbox_ui_actions_script.dart';

/// 沙箱基础环境变量与 DOM 操作脚本生成器中立别名
typedef SandboxDomScript = HikerEnvDomScript;

/// 沙箱基础环境变量挂载与 DOM/UI Action 局部操作脚本生成器门面
///
/// 核心脚本已拆解至 [SandboxContextScript] 与 [SandboxUiActionsScript]，
/// 本类保持 100% 既有 `build(...)` 契约兼容。
class HikerEnvDomScript {
  static String build({
    required String ruleJson,
    required String pageListJson,
    required String currentUrlJson,
    required int page,
    required String myCateJson,
    required String inputJson,
    required String keywordJson,
    required String myTypeJson,
    required int? myIndex,
    required String ruleUrlJson,
    required String defaultUaJson,
    required String myParamsJson,
    required String htmlJson,
    required String varCacheJson,
    required String preloadedUrlJson,
  }) {
    final contextPart = SandboxContextScript.build(
      ruleJson: ruleJson,
      pageListJson: pageListJson,
      currentUrlJson: currentUrlJson,
      page: page,
      myCateJson: myCateJson,
      inputJson: inputJson,
      keywordJson: keywordJson,
      myTypeJson: myTypeJson,
      myIndex: myIndex,
      ruleUrlJson: ruleUrlJson,
      defaultUaJson: defaultUaJson,
      myParamsJson: myParamsJson,
      htmlJson: htmlJson,
      varCacheJson: varCacheJson,
      preloadedUrlJson: preloadedUrlJson,
    );
    final uiPart = SandboxUiActionsScript.build();
    return '$contextPart\n$uiPart';
  }
}
