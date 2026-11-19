# 提案: 修复 WAF 验证盾嗅探误判与 403/404 错误页阻断防御 (fix-waf-captcha-false-positive-and-error-guard)

## 1. 为什么提出此变更 (Why)

在桌面端与移动端运行海阔视界规则（如《枫叶影院》、《毒舌电影》、影视聚合规则等）时，用户频繁遭遇误弹 **“源站安全人机验证”** 模态窗的问题。在弹出的 WebView 内部，用户看到的却是：
- **`403 Forbidden nginx`**（如访问受限或触发 IP 黑名单重定向至 `/block.html`）；
- **`404 Not Found`**（如规则请求的 API 二级路径已在源站下线或失效）。

经排查，产生该严重体验问题的技术根因如下：
1. **WAF / 人机验证启发式嗅探过于宽泛，产生大量假阳性（False Positives）**：
   在 `EngineNetworkBridge.isCaptchaOrWafResponse` 中，直接匹配了 `lower.contains('cloudflare')` 与 `lower.contains('ray id:')`。由于 Cloudflare 是主流 CDN，其托管站点发生 **404 Not Found、403 Forbidden、502/521/522 宕机** 时，返回的默认错误页底部均带有 `<center>cloudflare</center>` 与 `Ray ID`。导致引擎将**死链、IP 拒绝、服务器宕机等普通网络错误误判为人机验证盾**，强行唤起验证模态窗。
2. **WebView 模态窗看门狗探针存在“假通过”缺陷**：
   `HikerBrowserService` 与 `BrowserCaptchaModal` 内部的 JS 探针采用 `(!isShield && b.length > 40 && !running)` 作为放行判定。当页面加载为字符数超过 40 的 404/403 页面时，因页面不含 `Just a moment`，探针误判为“验证通过”，自动关闭并提示成功；随后主页面静默刷新再次请求失败，引发**死循环弹窗**。
3. **缺少错误页识别与交互引导**：
   当源站确实返回 403/404 时，弹窗仍显示“请在下方完成人机验证”，页面中实际并无任何可交互的验证码（无滑块、无 Turnstile 勾选框），造成用户无法操作。

## 2. 变更内容 (What Changes)

1. **精准化 WAF / 人机盾特征匹配并排除纯错误响应 (`lib/core/engine/bridge/engine_network_bridge.dart`)**：
   - 彻底废除单一关键词 `'cloudflare'` 与 `'ray id:'` 泛匹配；
   - 引入前置纯错误过滤：针对 `404 Not Found`、`403 Forbidden`（且无 challenge 控件）、`502/503/521/522/524` 等明确 HTTP 错误，直接判定为非验证盾；
   - 严格限定真正的 Cloudflare 质询特征（如 `challenge-platform`、`cf-turnstile`、`challenges.cloudflare.com`、`cf_chl_`、`Just a moment...`、`Checking your browser`、`Verify you are human` 等）与国内主流验证码特征（`人机验证`、`滑动验证`、`拖动滑块`、`安全验证`、`waf-block`、`captcha.php?type=` 等）。
2. **强化 WebView 弹窗探针与 403/404 错误态感知 (`lib/core/browser/hiker_browser_service.dart` & `browser_captcha_modal.dart`)**：
   - JS 探针精准识别 `403 Forbidden`、`404 Not Found`、`502/521` 错误页面，**杜绝将错误页判定为 `passed = true`**；
   - 当探测到不可恢复的 403/404 状态时，弹窗顶部/底部即时展示友好的错误提示（“源站拒绝访问或接口失效，非人机验证盾”），并将操作按钮转为安全关闭，终止死循环刷新。
3. **强化安全单元测试守卫 (`test/features/captcha_false_positive_and_error_guard_test.dart`)**：
   - 验证 404、403、502 页面（含 Cloudflare 页脚）100% 不误判为人机盾；
   - 验证真实 Cloudflare 5s 盾与滑动验证码 100% 正确触发；
   - 验证 JS 探针对 403/404 错误页绝不判定为 pass。

## 3. 验收标准 (Acceptance Criteria)

1. **契约校验**：执行 `npx openspec validate --specs` 100% 校验通过无报错；
2. **零误报**：对返回 404 / 403（如 `block.html`）/ 502 的网页请求不再误触发人机验证弹窗；
3. **零假通过**：WebView 即使打开了 403/404 页面，探针绝不误报“验证已通过”；
4. **测试门禁**：新增专项测试通过，整体测试套件绿色稳定。
