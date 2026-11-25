# 实施任务清单

- [x] 1. 收紧 `ActionPipelineSplitter.isDirectInputJsUrl` 协议排除与 `\binput\b` 边界校验，以及 `HikerActionDispatcher` 输入框 URI 保护
- [x] 2. 将 `ActionMediaParser` 收敛为委托 `PlaybackPayloadParser` 与 `ScriptActionParser` 的轻量门面，消除双份代码漂移
- [x] 3. 在 `JsEngineCodeExecutor` 增加语法/执行异常时的脱敏脚本首段摘要日志
- [x] 4. 补充单元测试并通过 `openspec validate`、`flutter analyze`、`flutter test` 与文件行数门禁
