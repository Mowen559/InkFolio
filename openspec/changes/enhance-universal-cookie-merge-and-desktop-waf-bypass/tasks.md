# Implementation Tasks

- [x] 1. 在 `HybridCookieBridge` 中提供公有 `mergeCookies(String primary, String fallback)` 接口 <!-- id: 1 -->
- [x] 2. 在 `HikerHttpExecutor` 中增强请求头 Cookie 的智能合并逻辑 <!-- id: 2 -->
- [x] 3. 在 `HikerNetworkBridge.executeFetchSync` 中同步增强 Cookie 智能合并 <!-- id: 3 -->
- [x] 4. 在 `HikerBrowserService` 与 `BrowserCaptchaModal` 中强化桌面端指纹注入与 404 跳转防御 <!-- id: 4 -->
- [x] 5. 从 `hasPassedCookie` 中移除 `PHPSESSID` 误判，精准识别真正过盾凭据 <!-- id: 5 -->
- [x] 6. 编写单元测试并运行现有单测套件验证（包括 `flutter test`，15/15 全部通过） <!-- id: 6 -->
- [x] 7. 在契约问题台账登记并在根目录建立索引 <!-- id: 7 -->
