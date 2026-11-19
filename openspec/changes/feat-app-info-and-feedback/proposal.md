# 提案: 移动端与仿真器应用信息展示与问题反馈通道对齐 (feat-app-info-and-feedback)

## 1. 为什么提出此变更 (Why)

在 DeepCloud 多端生态中，Electron 桌面端（`deepcloud-ui`）已具备成熟的运行环境指纹提取与统一问题反馈服务（`FeedbackService` 与 `FeedbackDialog`），能够自动采集客户端版本、系统发行版、硬件架构，并直通发版主仓库 `Mowen559/deepcloud-releases` 生成结构化工单。
而移动端与仿真器端（`deepcloud-client`）：
1. **缺少统一的应用与设备信息展示入口**：用户在手机、平板或仿真器上遇到问题时，无法直观查看当前应用版本号、系统版本以及手机品牌型号，排查问题成本高。
2. **缺少开箱即用的问题反馈渠道**：移动端用户遇到闪退、规则解析失败或界面异常时，缺乏直接提交 Issue 和工单的入口，无法与 Electron 端的反馈机制同构对齐。

## 2. 变更内容 (What Changes)

1. **引入与封装跨平台设备与应用信息服务 (`lib/core/device/app_device_info_service.dart`)**：
   - 采集应用名称、版本号（如 `1.0.0+1`）、构建模式；
   - 采集操作系统类型与精准版本号（如 `Android 14 (API 34)`、`Windows 11 (26100)`）；
   - 采集设备品牌（Brand，如 HUAWEI / Xiaomi / Samsung）、硬件型号（Model）与处理器架构；
   - 提供具备脱机与单测自省的平滑兜底机制，杜绝缺少硬件插件时崩溃。
2. **对齐 Electron 实现问题反馈服务 (`lib/core/feedback/app_feedback_service.dart`)**：
   - 数据契约 100% 对齐 `feedback-service.ts`：支持 `bug`（缺陷报错）、`feature`（功能建议）、`visual`（视觉与体验）、`other`（其他咨询）；
   - 支持本地配置 GitHub Bot Token 直连提交至 `Mowen559/deepcloud-releases`；
   - 支持双备用 Cloudflare/Serverless 反馈网关自动轮询；
   - 离线或网关异常时，平滑降级生成预填参数的 GitHub Issue 链接并调用系统浏览器或提供一键复制。
3. **设置页与诊断交互组件实现 (`lib/presentation/pages/sync/...`)**：
   - 在“多端协同与中枢设置”（`SyncPage`）中新增“支持与关于”专区；
   - 增加“应用信息与设备指纹”卡片，点击弹出 `AppInfoDialog` 查看完整参数并支持一键复制；
   - 增加“问题反馈与建议”卡片，点击弹出 `FeedbackDialog`，支持分类选择、多行描述、环境自动装载与提交工单。
4. **依赖引入 (`pubspec.yaml`)**：
   - 引入官方及主流插件 `package_info_plus`、`device_info_plus`、`url_launcher`。

## 3. 验收标准 (Acceptance Criteria)

1. **OpenSpec 门禁**：执行 `openspec validate --all` 100% 通过无报错；
2. **信息采集准确性**：`AppDeviceInfoService` 在 Android、Windows 及纯单元测试环境中均能稳定获取软硬件参数，不抛出异常；
3. **反馈协议对齐**：提交负载包含 `category`、`title`、`content`、`clientVersion`、`osInfo`，能正确生成标准工单或降级 URL；
4. **单测覆盖**：为设备采集与反馈服务编写单元测试并绿色通过；
5. **UI 规范**：遵循纯净中文原则，无多余英文括号，单文件严格控制在 300 行以内。
