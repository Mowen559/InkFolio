import 'hiker_env_dom_script.dart';
import 'hiker_env_dsl_script.dart';
import 'hiker_env_storage_script.dart';
import 'hiker_micro_kernel_script.dart';

/// 海阔视界基础运行时环境与微内核脚本构建器门面 (HikerSandboxKernel)
///
/// 专职负责：
/// 1. 组合首屏微内核垫片脚本 (HikerMicroKernelScript)；
/// 2. 组装 DOM/UI Action (HikerEnvDomScript)、存储/平台模拟 (HikerEnvStorageScript)
///    与全功能链式 DSL (HikerEnvDslScript) 完整运行时沙箱环境；
/// 3. 保留对 HikerJsEngine 与外层系统的 100% 契约兼容。
class HikerSandboxKernel {
  /// 生成首屏微内核垫片脚本
  static String buildMicroKernelScript() {
    return HikerMicroKernelScript.build();
  }

  /// 组装海阔视界完整环境变量与 API 原生垫片脚本
  static String buildEnvironmentScript({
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
    final buffer = StringBuffer();

    // 1. 基础环境上下文与 DOM / UI Action 操作 API
    buffer.write(HikerEnvDomScript.build(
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
    ));

    // 2. 持久化存储 storage0、平台类模拟与云口令垫片
    buffer.write(HikerEnvStorageScript.build());

    // 3. 全功能链式 DSL 构造器、fy_bridge_app 与网络管道
    buffer.write(HikerEnvDslScript.build());

    return buffer.toString();
  }
}
