<div align="center">

<img src="./docs/hero-banner.png" alt="墨海云笈 · InkFolio — 一款纯粹中立的跨端低代码规则执行器" width="100%" />

<br />

[![License: AGPL-3.0](https://img.shields.io/badge/License-AGPL_3.0-blue.svg)](./LICENSE)
[![官网下载](https://img.shields.io/badge/%E4%BA%91%E7%AB%AF%E5%AE%98%E7%BD%91-mowen.cc.cd-2F81F7.svg)](https://mowen.cc.cd/download/)

[云端官网与下载](https://mowen.cc.cd/download/) · [简体中文](./README.md) · [English](./README.en.md)

</div>

---

## 简介

**墨海云笈（InkFolio）** 是一款面向低代码规则与轻量扩展生态的**跨端通用执行器**。它自身不包含任何预设站点、业务脚本或媒体内容，仅提供安全隔离的沙箱运行环境、HTML/JSON 数据解析、通用播放器与多端数据同步能力，由用户自行导入外部规则或订阅源运行。

> **云端官网直达**：[https://mowen.cc.cd/download/](https://mowen.cc.cd/download/)

---

## 界面预览

### 影客（影视聚合外壳）

| 首页 · 沉浸式轮播与推荐 | 详情页 · 元数据与演职员 |
| :---: | :---: |
| ![影客首页](./docs/screenshots/yingke-home.jpg) | ![影客详情页](./docs/screenshots/yingke-detail.jpg) |

| 播放器 · 4K 分屏、弹幕与一起看 | 负一屏侧边栏 · 统一管理 |
| :---: | :---: |
| ![影客播放器](./docs/screenshots/yingke-player.jpg) | ![负一屏侧边栏](./docs/screenshots/sidebar-recent.jpg) |

### 枕音（音乐播放器外壳）

| 推荐首页与歌单广场 | 搜索面板 · 历史与热搜 |
| :---: | :---: |
| ![枕音首页](./docs/screenshots/zhenyin-home.jpg) | ![枕音搜索面板](./docs/screenshots/zhenyin-search-suggest.jpg) |

| 搜索结果列表 | 黑胶播放器 · 滚动歌词 |
| :---: | :---: |
| ![枕音搜索结果](./docs/screenshots/zhenyin-search-results.jpg) | ![枕音黑胶播放器](./docs/screenshots/zhenyin-player.jpg) |

| 声音调节器 · 10 段均衡器与音调升降 |
| :---: |
| ![枕音声音调节器](./docs/screenshots/zhenyin-equalizer.jpg) |

---

## 多生态规则支持

- **海阔视界**：兼容经典海阔视界规则脚本与小程序包导入，提供隔离 JS 沙箱运行时、网页嗅探与本地调试。
- **TVBox**：支持 TVBox JSON 订阅与 Spider JAR 运行（Android 原生支持，PC 桌面端支持受管 JVM 运行时与可选局域网协同）。
- **猫源（CatVod）**：支持 CatVod JS / 扩展源生态接入，统一映射至通用目录、详情与播放流程。
- **Python**：支持 `.py` 扩展源直接导入与运行，自动适配分类、搜索、详情与播放接口。
- **声明式 DSL**：原生支持 DeepPage DSL，提供本地试跑、调试日志与实时热预览。

---

## 全端覆盖 · 一处规则，处处运行

| 平台 | 支持形态 | 安装方式 |
| :--- | :--- | :--- |
| **Android** | 手机 / 平板 | 下载对应架构 `.apk` 直接安装（推荐 `arm64-v8a`） |
| **Android TV** | 智能电视 / 电视盒子（Leanback + D-Pad 遥控器） | 主流 64 位盒子选 `arm64-v8a`，老旧 32 位盒子选 `armeabi-v7a` |
| **iOS** | iPhone / iPad | 下载 `.ipa` 通过自签工具安装 |
| **Windows** | 64 位桌面端 | 下载 `.exe` 安装向导或 `.zip` 绿色便携版 |
| **macOS** | Apple Silicon / Intel | 下载 `.dmg` 安装镜像拖入「应用程序」 |

---

## 核心特性

- **多格式规则沙箱**：统一支持海阔视界、TVBox、猫源（CatVod）、Python 与原生声明式 DSL，支持本地试跑、调试日志与实时热预览。
- **全端统一体验**：同一套规则可在手机触控、平板大屏、Android TV（支持桌面 Leanback 入口、方向键寻焦与遥控器控制播放）与 PC 桌面端无缝运行。
- **影音与音频增强**：支持 4K 播放、弹幕、跳过片头、投屏、一起听·看，以及黑胶歌词界面与 10 段均衡器 / 音调升降。
- **多端数据同步**：支持 WebDAV 云端备份与局域网直连快传，收藏、历史与规则配置跨设备互通。
- **AI / MCP 协同**：内置本地 MCP 服务，支持外部 AI 助手辅助分析网页结构、校验与调试规则。

---

## 插槽与 WebBundle 扩展能力

应用内置**统一插槽系统**，支持在不改动客户端源码的情况下扩展界面与交互：

- **可挂载插槽位置**：支持 `toolbar.global`（全局工具栏）、`sidebar.panel`（侧边栏面板）、`player.controlBar` / `player.moreMenu` / `player.sidePanel` / `player.overlay`、`player.background`（音频播放背景皮肤，单选互斥且默认不抢占点击与焦点）、`reader.toolbar`（阅读器工具栏）、`file.contextMenu`、`detail.actions` 以及用户自定义 `custom.*` 插槽。
- **两种接入载体**：
  1. **声明式 DeepPage DSL 插槽**：在规则包 `contributes.slots` 中声明（随规则仓库或本地导入自动注册）。
  2. **编译前端包 WebBundle（`.zip`）**：可在「侧边栏 → 插槽管理 → 导入编译前端包 (.zip)」导入任意 React / Vue / Svelte / Tailwind / 原生 HTML 构建的静态产物（根目录需包含 UTF-8 无 BOM 的 `mohai-slot.json` 与 `index.html`），并通过零依赖桥接 SDK（`mohai-web-bridge`）直驱宿主能力。
- **受控权限与主题同步**：
  - 按需声明最小权限（`player.read`、`player.control`、`player.capture`、`player.configure`、`storage.isolated`、`net.request`、`host.openUrl`、`host.toast`、`role.invoke`、`host.navigate`），首次调用敏感权限由用户显式授权；
  - 自动同步宿主 `--mohai-primary` / `--mohai-bg` / `--mohai-surface` / `--mohai-fg` / `--mohai-border` CSS 变量与明暗主题，支持通过 `media.onSnapshot(cb)` 零轮询接收播放状态与实时歌词快照。
- **二进制与 `.wasm` 安全边界**：
  - 出于跨端安全红线，**WebBundle `.zip` 严禁包含 `.so`、`.dll`、`.dylib`、`.exe`、`.bat`、`.cmd`、`.sh` 等原生可执行或动态库文件**（导入校验直接拦截）；
  - **支持 `.wasm`（WebAssembly）**：本地静态服务已放行 `'wasm-unsafe-eval'` 与 `application/wasm` MIME，C / C++ / Rust / Go 等编译型算法可编译为 `.wasm` 随前端包跨全端运行。
  - 若需运行桌面端 TVBox/海阔的 Android `.so` 签名库或重型环境（Python / Node / Java），需通过宿主受控运行底座（如 PC 端 `unidbg` 运行包或环境依赖底座）间接调用，而不能直接打进插槽包。

---

## 参与共创

**墨海云笈（InkFolio）** 是一个持续演进的开源生态，我们衷心欢迎每一位热爱技术与创作的朋友加入，共同把它打磨得更好。无论你擅长什么，都能在这里找到参与方式：

- **功能与修复**：改进跨端播放体验、沙箱兼容性、性能与稳定性，或排查修复已知问题。
- **扩展与设计**：贡献通用的无业务耦合小组件、主题皮肤、交互优化与界面打磨。
- **文档与测试**：完善使用教程、开发指南、测试用例，或在真机上协助验证并反馈问题。
- **创意与讨论**：在 Issues 或 Discussions 中分享你的想法、使用场景与改进建议。

**如何参与**：
1. 欢迎 **Fork 本仓库**，基于最新 `main` 分支新建特性分支，完成后发起 **Pull Request**。
2. 请保持代码简洁、模块清晰，尽量附带必要的测试与说明；所有提交需遵循 **中立纯净原则**，**请勿在 PR、Issue 或提交说明中夹带任何第三方站点规则口令、盗版链接或私密凭据**。
3. **署名与协议**：所有被采纳的贡献（含直接合并与挑选整合）均完整保留原作者署名并致谢；提交贡献即表示你同意以本仓库采用的 **AGPL-3.0** 协议发布。

---

## 合规与免责声明

1. **纯中立执行器定位**：本程序仅作为低代码规则的中立沙箱测试器与执行容器，**严禁且绝不内置任何业务代码、爬虫脚本或音视频直链**。
2. **用户自主加载**：所有运行的规则与内容均由用户自行编写、导入或从第三方仓库加载，数据请求均在用户本地设备直接完成。
3. **仅限学习研究**：请勿将本工具用于任何违反当地法律法规或侵害第三方合法权益的用途；因第三方规则或外部源站引发的任何风险由使用者自行承担。
