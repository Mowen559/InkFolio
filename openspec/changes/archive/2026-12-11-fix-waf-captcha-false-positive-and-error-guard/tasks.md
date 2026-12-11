# 任务清单: fix-waf-captcha-false-positive-and-error-guard

- [x] 1. 修复 `EngineNetworkBridge.isCaptchaOrWafResponse` 嗅探逻辑，排除 403/404/50x 纯错误页 (`lib/core/engine/bridge/engine_network_bridge.dart`)
- [x] 2. 增强 `HikerBrowserService` 弹窗看门狗探针，阻止 403/404 伪放行并增加源站阻断提示 (`lib/core/browser/hiker_browser_service.dart`)
- [x] 3. 同步优化 `BrowserCaptchaModal` 探针与错误状态处理 (`lib/core/browser/browser_captcha_modal.dart`)
- [x] 4. 编写针对 403/404 错误页排除与真实验证盾识别的专项单元测试 (`test/features/captcha_false_positive_and_error_guard_test.dart`)
- [x] 5. 运行 `openspec validate --specs` 校验规范并运行全量自动化测试验证
