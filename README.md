# DeepCloud Client (Mobile & TV)

> 基于 **Flutter (Dart 3.x)** 构建的 DeepCloud 移动端与智能电视（Android TV / 电视盒子）跨端客户端。
> 与 PC 桌面端（Electron / Next.js）共享同一套规则与接口协议契约，专注于**移动触控手势**与**客厅十英尺遥控大屏体验**。

---

## 一、双端定位与架构分工

| 维度 | PC 桌面端 (`deepcloud-ui`) | 移动端 & TV 端 (`deepcloud-client`) |
| :--- | :--- | :--- |
| **技术底座** | Electron 30 + Next.js 16 + Tailwind 4 | **Flutter 3.24+ (Dart 3.x / Impeller 引擎)** |
| **核心职责** | 生产力工作台、规则编辑/调试、本地工具调度 | **内容消费、流媒体硬解播放、极致交互感官** |
| **交互形态** | 鼠标滚轮、多窗口、复杂数据大表、右键多选 | 📱 手机：手势滑动、画中画、离线缓存<br>📺 TV：D-Pad 遥控器焦点、空间寻焦 |
| **网络能力** | Node.js 底层穿透、`session.webRequest` 抓包嗅探 | Native 原生网络、防盗链 Header 毫秒注入 |

---

## 二、技术选型矩阵

* **跨端渲染**：Flutter 3.24+（自绘引擎，移动端 120Hz 丝滑，TV 低内存防爆）
* **流媒体播放底座**：[`media_kit`](https://pub.dev/packages/media_kit)（基于 **libmpv**，原生支持防盗链 Request Header 注入、4K/H.265/AV1 硬解、外挂字幕、音频直通）
* **规则沙箱解析**：[`flutter_js`](https://pub.dev/packages/flutter_js)（集成 QuickJS / JavaScriptCore，后台纯脱机并发执行 JS 规则）
* **网络与拦截**：`dio`（支持拦截器、代理抓包与自签证书绕过）
* **本地持久化**：`drift` (SQLite) 或 `isar`（规则源、播放足迹、历史记录）
* **TV 焦点与遥控器**：`FocusNode` + `flutter_tv`（遥控器按键导航、卡片高亮放大）

---

## 三、推荐项目目录结构 (Clean Architecture + Feature-first)

```text
lib/
├── app.dart                     # 顶层 App 配置与全局主题
├── main.dart                    # 入口文件（设备类型探测、环境初始化）
│
├── core/                        # 【核心基建层】（双端 100% 共享）
│   ├── device/                  # 设备探测（isTV / isPhone / isTablet）
│   ├── engine/                  # 海阔 JS 规则沙箱与解析引擎
│   ├── network/                 # Dio 网络拦截器与防盗链 Header 注入
│   ├── player/                  # media_kit 播放内核封装
│   ├── storage/                 # Drift 本地数据库
│   └── theme/                   # 颜色、字体与 Design Tokens
│
├── features/                    # 【业务特性层】（按业务拆分，UI自适应双端）
│   ├── explore/                 # 资源发现与首页推荐
│   │   ├── presentation/
│   │   │   ├── views_mobile/    # 📱 手机触控界面
│   │   │   └── views_tv/        # 📺 TV 遥控器大屏界面
│   ├── player/                  # 全功能播放器页面
│   ├── rule_manager/            # 规则管理（扫码导入、订阅更新）
│   └── history/                 # 播放历史与收藏
│
└── shared/                      # 【跨业务通用组件】
    └── widgets/
        ├── app_image.dart       # 内存防爆缩略图组件
        ├── tv_focusable.dart    # 遥控器选中放大卡片组件
        └── responsive_layout.dart # 自适应设备分流容器 (AdaptiveView)
```

---

## 四、本地开发环境准备

1. **安装 Flutter SDK**：
   * 下载安装 Flutter SDK (3.24+ 或更高稳定版本)：https://docs.flutter.dev/get-started/install
   * 将 `flutter/bin` 添加至系统环境变量 `PATH`
   * 运行 `flutter doctor` 检查 Android 工具链完整性
2. **初始化 Flutter 工程模板**：
   在当前目录运行：
   ```bash
   flutter create . --org com.deepcloud --platforms=android,ios
   ```
3. **连接调试设备**：
   * 手机：打开 USB 调试；
   * 电视/盒子：开启网络 ADB，运行 `adb connect <电视盒子IP>` 即可真机热重载。
