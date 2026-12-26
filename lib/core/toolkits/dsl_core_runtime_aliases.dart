import '../../domain/dsl/deep_page_models.dart';

/// 基于 DeepApp 包自身 `replaces` 声明的纯 DSL 驱动兼容映射器（零硬编码规则 ID）。
///
/// 规则包在顶层声明：
/// ```json
/// "replaces": {
///   "<old-app-id>": { "pipelinePrefix": "foo_", "pagePrefix": "foo_" }
/// }
/// ```
/// 或简写数组 `["<old-app-id>"]`。未来合并/拆分/更名任何底座都无需修改客户端代码。
class DslCoreRuntimeAliases {
  DslCoreRuntimeAliases._();

  /// 若 [resolvedPkg] 通过 `replaces` 声明了对 [requestedAppId] 的替代且配置了
  /// `pipelinePrefix`，优先返回带前缀的专属 pipeline 名；否则回退至原名。
  static String resolvePipelineName(
    DeepAppPackage resolvedPkg,
    String requestedAppId,
    String requestedPipeline,
  ) {
    final cleanPipe = requestedPipeline.trim();
    final spec = resolvedPkg.replaces[requestedAppId.trim()];
    if (spec != null && spec.pipelinePrefix.isNotEmpty) {
      final prefixed = '${spec.pipelinePrefix}$cleanPipe';
      if (resolvedPkg.pipelines.containsKey(prefixed)) {
        return prefixed;
      }
    }
    return cleanPipe;
  }

  /// 若 [resolvedPkg] 通过 `replaces` 声明了对 [requestedAppId] 的替代且配置了
  /// `pagePrefix`，优先返回带前缀的专属页面 ID；否则回退至原页面 ID 或包入口页。
  static String resolvePageName(
    DeepAppPackage resolvedPkg,
    String requestedAppId,
    String requestedPage,
  ) {
    final cleanPage = requestedPage.trim().isEmpty ? 'home' : requestedPage.trim();
    final spec = resolvedPkg.replaces[requestedAppId.trim()];
    if (spec != null && spec.pagePrefix.isNotEmpty) {
      final prefixed = '${spec.pagePrefix}$cleanPage';
      if (resolvedPkg.pages.containsKey(prefixed)) {
        return prefixed;
      }
    }
    return resolvedPkg.pages.containsKey(cleanPage) ? cleanPage : resolvedPkg.entryPage;
  }
}
