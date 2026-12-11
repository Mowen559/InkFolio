# Tasks: 修复视频未起播时切回桌面误入系统画中画、回窗卡死无法播退及划掉进程后小窗残留

- [x] 1. 创建 OpenSpec 变更提案并校验通过
- [x] 2. 修改 `AndroidManifest.xml`、新增 `PipTaskMonitorService.kt` 并升级 `MainActivity.kt` 的系统 PiP 生命周期、状态同步、关闭检测与任务移除清理
- [x] 3. 升级 `VideoPipManager`（新增 `SystemPipReadiness`、`syncAutoPipPolicy`、`syncSystemPipState` 与 `onSystemPipDismissed` 监听）并修复 `PlayerWindowController`
- [x] 4. 在 `PlayerPage`、`PlayerPlaybackPart`、`PlayerOverlaysPart`、`PlayerControlsPart`、`PlayerSourceHealPart`、`PlayerStagePart` 中接入自动 PiP 实时同步、前后台/PiP 恢复与未起播直退逻辑（严守单文件 ≤ 500 行）
- [x] 5. 新增单元测试与组件测试（`test/core/system_pip_readiness_and_exit_test.dart`），执行 `flutter analyze`、`flutter test`、`openspec validate` 与 `npm run check:file-size`
- [x] 6. 双向登记《契约问题台账.md》与 `docs/contracts/2026-11/ledger-2026-11-W5.md`
