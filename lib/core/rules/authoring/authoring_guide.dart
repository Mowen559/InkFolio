import 'rule_content.dart';

class AuthoringGuide {
  static const markdown = '''
## 可信规则开发闭环（rule-authoring-v1）

先调用 list_host_capabilities(category="authoring") 核对实际执行器与版本。保留 get_rule 返回的 targetRuleId 和 contentHash，业务 version 不是并发基线。

patch_rule_draft(rule, baseContentHash, ops) 只修订内存副本，支持 add/replace/remove/test；补丁诊断失败不代表已保存。重跑必须传新 rule。test_rule_draft 支持 cases（最多 8 例）、assertions、requestId 和 totalTimeoutMs；断言可用 minItems、requiredFields、allowedUrlSchemes、contains:{field,value}、distinctFromCase 与 identityField。未请求的入口始终未覆盖。

外层 OK 只表示工具返回，必须检查 stages.validation/execution/assertions、verification.status。无断言的执行完成不是整规则认证。日志用 get_rule_debug_logs(runId/requestId,cursor,limit) 查询，不能按同标题混查证据。

preview_rule_draft / preview_deep_app 的 preview.phase 分为 published、received、rendered、failed、superseded；只有宿主 ACK 才是 rendered。previewing=true 不是已显示，更不证明 Android 或媒体解码。

保存已有规则使用 save_rule(intent="update", targetRuleId, expectedContentHash, idempotencyKey, rule)。显式新建使用 intent="create"。CONTENT_CONFLICT 时保留草稿、重新 get_rule 后合并，禁止自动覆盖。generate_deep_app(save=true) 使用相同前置条件。

保存响应丢失时先用 save_rule(receiptOnly=true,idempotencyKey) 查询原回执；不要盲目重建。提交回执区分 inputContentHash 与 committedContentHash，附 normalizedRule 和 normalizationChanges，规范化变化后旧试跑证据不自动认证落库版。离线静态合格草稿可以保存，状态仍为运行未验证。

运行回执最多 32 条 / 15 分钟；提交回执最多 256 条 / 24 小时。过期明确报告，不能承诺永久幂等。传统 /saveRule 和独立 Hiker MCP 标记 legacy-unprotected，不具备安全提交保证。
''';
  static Map<String, dynamic> metadata() => {
        'authoringContract': RuleContent.contract,
        'workflowUri': 'deepcloud://docs/rule-dev-workflow',
        'guide': markdown
      };
}
