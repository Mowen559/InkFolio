# 设计文档: fix-waf-captcha-false-positive-and-error-guard

## 1. 架构与流程设计

### 1.1 响应启发式分类状态机

```
                      网络响应文本 (Response Body)
                                  │
                                  ▼
           ┌──────────────────────────────────────────────┐
           │ 1. 纯错误响应过滤器 (Pure Error Exclusion)   │
           │  • 404 Not Found / Page not found            │
           │  • 403 Forbidden (nginx/apache 且无盾)       │
           │  • 502/503/521/522/524 基础设施宕机          │
           └──────────────────────┬───────────────────────┘
                                  │
                   ┌──────────────┴──────────────┐
                   │ 是 (纯错误)                 │ 否
                   ▼                             ▼
           【返回 false】           ┌─────────────────────────────┐
          (不触发验证弹窗)          │ 2. 真实人机质询特征识别      │
                                    │  • Turnstile / 5s 盾        │
                                    │  • challenge-platform       │
                                    │  • 国内滑块 / 拖动验证      │
                                    └──────────────┬──────────────┘
                                                   │
                                    ┌──────────────┴──────────────┐
                                    │ 匹配                        │ 未匹配
                                    ▼                             ▼
                             【返回 true】                  【返回 false】
                            (唤起过盾弹窗)                 (正常解析)
```

### 1.2 弹窗 JS 看门狗双模探针

在 `HikerBrowserService` 与 `BrowserCaptchaModal` 中注入轻量探针，返回结构化状态：
```javascript
{
  passed: boolean,      // 真正脱离盾且具备业务正文
  isShield: boolean,    // 正在运行 Cloudflare / 国内验证盾
  isError: boolean,     // 命中 403 / 404 / 502 错误页
  errorDesc: string     // 错误描述（'403_forbidden' | '404_not_found' 等）
}
```
- 若 `isError === true`：探针立即设置 UI 为阻断状态，禁止触发 `handlePassVerified`，展示关闭按钮，防止死循环。
- 若 `passed === true` 且 `!isError`：捕获凭证并关闭弹窗。

## 2. 关键代码变更点

1. `lib/core/engine/bridge/engine_network_bridge.dart`
   - 重构 `isCaptchaOrWafResponse(String? text)`：增加否定断言（Negative Lookaround / Regex / Keywords exclusion）。
2. `lib/core/browser/hiker_browser_service.dart` & `browser_captcha_modal.dart`
   - 优化 InAppWebView 探针脚本，提取 `isError` 状态；
   - 监听并渲染源站阻断提示与退出通道。
