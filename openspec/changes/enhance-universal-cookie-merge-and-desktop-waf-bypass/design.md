# Technical Design: 通用 Cookie 增量智能合并与桌面端反爬跳转防御

## 1. 架构设计与流程图

```
                       ┌───────────────────────────────────────────────┐
                       │          海阔规则 (Rule Sandbox)               │
                       │ request(url, { headers: { Cookie: 'qv_ck' }}) │
                       └──────────────────────┬────────────────────────┘
                                              │ 显式传参 Cookie (可能缺少签名)
                                              ▼
                       ┌───────────────────────────────────────────────┐
                       │    HikerHttpExecutor / HikerNetworkBridge     │
                       │        (底层网络请求拦截与桥接中枢)             │
                       └──────────────────────┬────────────────────────┘
                                              │
              ┌───────────────────────────────┴───────────────────────────────┐
              ▼                                                               ▼
   [提取全局过盾有效 Cookie]                                      [提取规则显式传入 Cookie]
HybridCookieBridge.getMergedCookieForHost                   explicitHeaders['Cookie']
(含 captcha_login_sign / cf_clearance)                                        │
              │                                                               │
              └───────────────────────────────┬───────────────────────────────┘
                                              │ Key-Value 智能增量合并
                                              ▼
                              HybridCookieBridge.mergeCookies(
                                 explicitCookie, activeDomainCookie
                              )
                                              │
                                              ▼
                                 实际外发 HTTP 请求头:
                   Cookie: PHPSESSID=xxx; captcha_login_sign=yyy
                                              │
                                              ▼
                                      源站通过鉴权，放行！
```

## 2. 核心模块与实现细节

### 2.1 HybridCookieBridge 暴露公有 mergeCookies 接口
- 提供 `String mergeCookies(String primaryCookie, String fallbackCookie)`：
  解析两份 Cookie 字符串为键值对，若 Key 冲突以 `primaryCookie` 优先；若 `primaryCookie` 中缺失某个 Key（例如 `captcha_login_sign`、`cf_clearance`），则从 `fallbackCookie` 自动补充。

### 2.2 HikerHttpExecutor & HikerNetworkBridge 增量补全
- 在组装网络请求头时：
  ```dart
  final activeCookie = HybridCookieBridge.instance.getMergedCookieForHost(
    uri.host,
    ruleTitle: ruleTitle,
    preloadedCookie: preloadedCookie,
  );
  if (hasCookie && explicitCookie != null && explicitCookie.isNotEmpty) {
    final merged = HybridCookieBridge.instance.mergeCookies(explicitCookie, activeCookie);
    req.headers.set(HttpHeaders.cookieHeader, merged);
  } else if (activeCookie.isNotEmpty) {
    req.headers.set(HttpHeaders.cookieHeader, activeCookie);
  }
  ```

### 2.3 桌面端移动指纹伪装与 404 跳转拦截
- 在 WebView `initialScripts`（`AT_DOCUMENT_START` 阶段）：
  - 无条件注入 `Object.defineProperty(navigator, 'platform', { get: () => 'Linux armv8l' })`；
  - 注入 `Object.defineProperty(navigator, 'maxTouchPoints', { get: () => 5 })`；
  - 拦截 `window.location` 针对 `404.html` 的属性赋值和 `assign`/`replace` 方法。

### 2.4 过盾探针净化
- 在 `HikerBrowserService` 与 `BrowserCaptchaModal` 中：
  - 将 `c.name.contains('PHPSESSID')` 与通用 `session` 从 `hasPassedCookie` 中移除；
  - 仅认 `cf_clearance`、`__cf_bm`、`verify_back_url`、`captcha_login_sign`。
