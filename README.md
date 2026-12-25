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

## 合规与免责声明

1. **纯中立执行器定位**：本程序仅作为低代码规则的中立沙箱测试器与执行容器，**严禁且绝不内置任何业务代码、爬虫脚本或音视频直链**。
2. **用户自主加载**：所有运行的规则与内容均由用户自行编写、导入或从第三方仓库加载，数据请求均在用户本地设备直接完成。
3. **仅限学习研究**：请勿将本工具用于任何违反当地法律法规或侵害第三方合法权益的用途；因第三方规则或外部源站引发的任何风险由使用者自行承担。
