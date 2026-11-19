# Change Proposal: 通用 Cookie 增量智能合并与桌面端反爬跳转防御

## 1. 背景与业务痛点
在海阔视界低代码规则运行与源站过盾过程中，用户反馈规则《快点播》（及类似 MacCMS 架构影视源）在通过人机验证弹窗后，首页仅渲染 8 个条目（7 个分类 Tab + 1 个【点击输入验证码解锁站点】兜底卡片），未展示影视内容。经深度抓包与白盒排查，存在两大架构级缺陷：
1. **规则私有变量隔离与 Cookie 覆盖断层**：海阔规则作者常用私有变量存储 Cookie（如《快点播》使用 `CKKEY = 'qv_ck'`），在发请求时执行 `opt.headers['Cookie'] = ck` 显式覆盖。而系统验证弹窗在捕获到放行签名（如 `captcha_login_sign`）后仅同步至全局凭证池与规则名统一凭据中。底层网络桥接器（`HikerHttpExecutor` / `HikerNetworkBridge`）此前在发现 `hasCookie == true` 时便放弃注入，导致发出的请求携带的是规则私有变量中残留的无签名旧凭据，源站再次拒绝。
2. **桌面端环境嗅探与 404/403 恶意重定向**：源站前端嵌入了平台反爬探针（`if (navigator.platform.indexOf("Win") == 0) window.location.href = "../404.html"`）。在 Windows 桌面端运行时，WebView 暴露的 `navigator.platform` 为 `"Win32"`，直接触发跳转至 404 或被 nginx 判为 403，导致用户在弹窗中根本未看到验证码输入框，误点“我已完成验证”强行放行。
3. **`PHPSESSID` 误判过盾**：验证弹窗此前在 `onLoadStop` 探测中将普通的会话 ID `PHPSESSID` 误当成“过盾放行凭证”，而在拦截输入验证码的初始页面中服务器便已下发了 `PHPSESSID`。

## 2. 拟实施解决方案
1. **网络层通用 Cookie 增量智能合并 (Universal Cookie Augmentation)**：
   在 `HikerHttpExecutor` 与 `HikerNetworkBridge` 中建立 Cookie 增量补全机制：当规则显式传入了 `Cookie` 请求头时，系统自动将其与全局 Cookie 罐（`HybridCookieBridge`）中的有效凭据进行 Key-Value 合并（以规则显式指定的优先，但全局池中拥有的过盾放行签名如 `captcha_login_sign`、`cf_clearance`、`__cf_bm` 等自动增量补齐）。
2. **桌面端移动指纹全方位武装与恶意跳转拦截**：
   在 `HikerBrowserService` 与 `BrowserCaptchaModal` 的 `initialScripts`（`AT_DOCUMENT_START` 阶段）中强制注入 `navigator.platform = 'Linux armv8l'` 与 `maxTouchPoints = 5`，并劫持 `window.location.href` 的 setter 与 `assign`/`replace`，对指向 `*404*` 的恶意跳转进行拦截。
3. **净化过盾探测凭证白名单**：
   从探针白名单中移除普通的 `PHPSESSID` 与通配 `session`，只允许真正的放行凭据或 DOM 脱盾判定。

## 3. 影响范围
- `deepcloud-client/lib/core/network/hybrid_cookie_bridge.dart`
- `deepcloud-client/lib/core/engine/hiker_http_executor.dart`
- `deepcloud-client/lib/core/engine/hiker_network_bridge.dart`
- `deepcloud-client/lib/core/browser/hiker_browser_service.dart`
- `deepcloud-client/lib/core/browser/browser_captcha_modal.dart`
- 对应单测与契约台账。
