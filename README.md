# DeepCloud Mobile & TV (全移动端与客厅大屏跨端 Flutter 客户端)

[![License: AGPL-3.0](https://img.shields.io/badge/License-AGPL_3.0-blue.svg)](https://www.gnu.org/licenses/agpl-3.0)

> 基于 **Flutter 3.x + 原生 QuickJS 跨平台沙箱 + libmpv 原生硬件加速解码器** 构建。
> 统一面向 **手机 (触控) / 折叠屏与平板 (自适应大屏) / Android TV 电视盒子 (D-Pad 遥控器 10-Foot 体验)**，并具备 WebDAV 与局域网 LAN 双轨全端数据同步能力。

> [!IMPORTANT]
> **程序性质与合规声明 (纯中立低代码测试器)**：
> **本程序仅作为面向低代码平台 (Low-Code Platform) 的中立沙箱测试器与执行容器 (Emulator / Sandbox Test Runner)，严禁且绝不内置任何业务代码、爬虫解析代码或特定媒体直链。**
> 它的全部能力在于为低代码开发者提供纯粹白盒的 JavaScript / QuickJS 沙箱调试环境、DOM 解析器与通用多媒体硬件解码视窗。所有执行的代码与规则必须 100% 由外部平台调试、用户自主导入或第三方独立订阅源加载。

---

## 〇、架构设计与核心特性矩阵

```
deepcloud-mobile / deepcloud-client
├── pubspec.yaml                 Flutter 统一依赖配置 (flutter_js, media_kit, sqflite, dio)
├── lib/
│   ├── main.dart                全局应用启动器、libmpv 内核初始化与路由中枢
│   ├── core/
│   │   ├── device/              【自适应体系】全端形态探测与断点计算
│   │   │   └── device_profile.dart  Compact / Medium / Expanded 屏幕分级与 60 栅格响应式列数
│   │   ├── engine/              【核心沙箱】跨平台 JavaScript 运行时
│   │   │   ├── js_engine.dart   基于 QuickJS 的异步 Promise fetch/request 通道、命名空间隔离变量
│   │   │   └── html_parser.dart 原生 DOM/CSS 解析器 (pdfh, pdfa, pd 算法)
│   │   ├── database/            【本地存储】脱机自治 SQLite 数据库 (hk_rules, hk_storage, hk_history, hk_favorites)
│   │   ├── network/             【网络底座】Dio + CookieJar + 代理网络中枢
│   │   ├── router/              【协议分发】hiker://, select://, toast:// 等自定义协议路由器
│   │   └── sync/                【全端同步】多端互通与备份调度中枢
│   │       ├── sync_models.dart 快照、WebDAV 配置与同步实体模型
│   │       ├── webdav_sync_service.dart 对齐 PC 端时光机的 WebDAV 云端备份拉取/推送
│   │       ├── lan_sync_service.dart 局域网 P2P 免输入秒级直连传输 (HTTP/WebSocket)
│   │       └── sync_manager.dart 全端同步统一协调器
│   ├── domain/
│   │   └── models/
│   │       ├── col_type.dart    海阔视界 60 栅格动态排版系统 (对齐 ArticleColTypeEnum)
│   │       ├── rule.dart        小程序规则实体模型 (对齐 ArticleListRule)
│   │       └── rule_item.dart   动态卡片模型 (title, img, desc, url, col_type)
│   └── presentation/
│       ├── components/          【自适应与 TV 组件】
│       │   ├── adaptive_scaffold.dart 手机底部 NavigationBar / 平板 NavigationRail / TV 遥控侧栏
│       │   ├── tv_focusable_card.dart TV 空间寻焦包装器 (FocusNode / 1.06x 微放大 / 外发光高亮边框 / OK 键触发)
│       │   └── col_type_resolver.dart 60 栅格卡片解析器 (movie_3, banner, flex_button 等全量接入寻焦)
│       └── pages/               【核心交互页面】
│           ├── home_page.dart   自适应瀑布流小程序主页与侧边栏
│           ├── detail_page.dart 二级影视详情与选集
│           ├── player_page.dart TV 遥控器左右键快进快退 OSD / 上下键音量 / 沉浸播放大舞台
│           ├── search_page.dart 聚合与站内搜索
│           ├── rules_manager_page.dart 小程序口令导入与管理
│           └── sync_page.dart   WebDAV 与局域网直连同步可视化操作台
```

---

## 一、点 2：Native 桥接函数补齐 (JS 沙箱深水区)

1. **异步 Promise 网络管道 (`fetch` / `request`)**：
   - 在 JS 沙箱内注入标准 `fetch(url, options)` 与 `request`，返回标准 Promise；
   - 底层由 Dart 原生 `AppHttpClient` (Dio + CookieJar) 承担网络传输，在请求完成后通过 `__resolveRequest(reqId, data)` 无缝唤醒 Promise，支持复杂 Header 与持久化 Cookie。
2. **移动端规范命名空间变量强隔离 (`getMyVar` / `putMyVar`)**：
   - 严格遵循 `ruleTitle + "@" + key` 单向前缀入库；
   - 沙箱启动时预热加载该规则专属前缀变量至 `global.__varCache`，实现 `getMyVar` **100% 同步即时读取**；
   - 调用 `putMyVar` 时即时更新内存缓存并通过原生通道异步持久化至 `hk_storage`，杜绝卡顿与穿透借用。
3. **安全环境脱钩 (`getCurrentActivity`)**：
   - `getCurrentActivity()` 返回 `null`，使得规则代码自动回退至标准的 `select://`、`input://` 协议，由 Flutter 弹窗与 BottomSheet 接管，彻底切除 Android 原生反射。

---

## 二、大小屏适配体系 (Responsive & Adaptive Layout)

1. **Material 3 响应式断点**：
   - `Compact` (宽度 < 600dp，手机竖屏)：展示底部 `NavigationBar`，`movie_3` 展示标准 3 列；
   - `Medium` (600dp <= 宽度 < 840dp，折叠屏、平板竖屏)：转换为左侧 `NavigationRail`，`movie_3` 扩展为 4 列；
   - `Expanded` (宽度 >= 840dp，大平板、横屏、桌面端)：`movie_3` 动态扩展为 5~6 列，彻底避免在大屏设备上海报被粗暴拉伸失真的问题。
2. **自适应脚手架 (`AdaptiveScaffold`)**：
   - 统一手机、平板、折叠屏的大屏 Master-Detail 与导航栏组织形态。

---

## 三、TV 端专属交互与空间寻焦 (10-Foot Experience)

1. **遥控器 D-Pad 空间寻焦系统 (`TvFocusable`)**：
   - 监听遥控器方向键导航（上、下、左、右）；
   - **视觉聚焦反馈**：获得焦点时平滑缩放 `1.06x`，并附带外发光高亮呼吸边框（Glow Border）与阴影抬升；
   - **按键事件映射**：遥控器 `OK / Select / Enter / Space` 键自动分发为 `onTap` 点击，`Menu` 键分发为长按与右键菜单；
   - 在触控手机端自动优雅降级为原生水波纹，一套代码兼顾双端。
2. **TV 多媒体大舞台 (`PlayerPage`)**：
   - 遥控器左/右方向键：步进快退/快进 10 秒，屏幕中央浮现清晰的 OSD 进度提示气泡；
   - 遥控器上/下方向键：直接调整音量并展示音量 OSD；
   - 遥控器确定键：即时切换暂停与播放；
   - 控制条在 4 秒无遥控按键动作时自动隐匿，保证视效纯净。

---

## 四、全端数据同步体系 (Cross-Platform Data Sync)

为了彻底解决 PC 桌面端、手机移动端、客厅 TV 端之间「规则繁琐重配、看剧进度脱节、电视打字艰难」的痛点，设计了**双轨并行同步中枢**：

### 轨道 A：WebDAV 云端时光机备份 (对齐 PC 端 `HikerWebDavSyncManager`)
* **支持服务**：坚果云、AList、Synology NAS、Nextcloud 等任何标准 WebDAV；
* **数据快照**：包含 `hk_rules`（规则库）、`hk_storage`（隔离变量）、`hk_history`（观看进度）、`hk_favorites`（收藏夹）；
* **功能特性**：支持一键「上传全量备份」与「从云端拉取合流」，支持启动时静默自动同步。

### 轨道 B：局域网 LAN 极速直连互传 (专为 TV 打造免密方案)
* **设计背景**：电视端用遥控器逐字输入长串 WebDAV 地址、账号和复杂密码极其繁琐易错；
* **极速直连**：
  1. TV 端在「多端同步」页面一键点击 **【开启电视接收模式】**，内置轻量 HTTP 服务立即在局域网端口（`19890`）就绪，屏幕展示本机 IP（如 `192.168.1.100:19890`）；
  2. 电脑端（PC `deepcloud-ui`）或手机端填入该 IP，点击 **【推送到目标】**；
  3. 毫秒级直接将 PC/手机上调优完毕的全量规则、会话 Token 与历史进度推送至电视，免敲一行密码，实现客厅大屏即开即用！

---

## 五、开源许可证 (License)

本项目采用 **[GNU Affero General Public License v3.0 (AGPL-3.0)](./LICENSE)** 强互惠（强传染性）开源许可证。

任何个人、团队或企业在修改、衍生、集成或将其作为网络云端服务（SaaS/PaaS）供用户远程交互使用时，均必须依法向所有终端用户无偿开源公开其完整对应的修改版源代码。详细条款请参阅 [LICENSE](./LICENSE)。

