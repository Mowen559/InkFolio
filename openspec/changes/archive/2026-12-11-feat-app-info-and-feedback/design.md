# 设计: 移动端与仿真器应用信息展示与问题反馈通道对齐 (feat-app-info-and-feedback)

## 1. 系统架构与交互流

```
用户操作 (设置页: SyncPage)
   │
   ├─► 点击 "应用信息与设备指纹" ──► AppInfoDialog
   │       │
   │       └─► 调用 AppDeviceInfoService.instance.getDeviceInfo()
   │               ├── package_info_plus: appName, version, buildNumber
   │               ├── device_info_plus: brand, model, osVersion, arch
   │               └── Platform 纯 Dart 兜底降级 (保障单测与异常容错)
   │
   └─► 点击 "问题反馈与建议" ──► FeedbackDialog
           │
           ├─► 自动加载环境指纹并展示预览 (版本 + 系统 + 机型)
           ├─► 用户选择分类 (缺陷报错 / 功能建议 / 视觉与体验 / 其他咨询)
           ├─► 用户填写标题、描述、联系方式 (可选配置 GitHub Token)
           │
           ▼
     AppFeedbackService.instance.submitFeedback(cmd)
           │
           ├─► 渠道 1 (用户配置了 Token): 直连 GitHub REST API (POST .../issues)
           │       └── 成功: 返回 IssueNumber 与 IssueUrl
           │
           ├─► 渠道 2: 轮询官方网关 (FEEDBACK_GATEWAY_URLS)
           │       └── 成功: 返回网关响应 IssueUrl
           │
           └─► 渠道 3 (脱机/失败降级): 生成预填规范 URL (GitHub Issues New)
                   └── 调用 url_launcher 打开浏览器或支持复制链接
```

## 2. 详细接口设计

### 2.1 设备与应用信息模型 (`AppDeviceInfo`)
```dart
class AppDeviceInfo {
  final String appName;
  final String version;
  final String buildNumber;
  final String osName;
  final String osVersion;
  final String deviceBrand;
  final String deviceModel;
  final String architecture;
  final bool isPhysicalDevice;

  String get clientVersion => 'v$version+$buildNumber';
  String get osInfo => '$osName $osVersion · $deviceBrand $deviceModel ($architecture)';
}
```

### 2.2 反馈数据传输对象 (`FeedbackCmd` & `FeedbackResult`)
```dart
enum FeedbackCategory {
  bug,
  feature,
  visual,
  other,
}

class FeedbackCmd {
  final String title;
  final String content;
  final FeedbackCategory category;
  final String? contact;
  final String? clientVersion;
  final String? osInfo;
  final String? botToken;
}

class FeedbackResult {
  final bool success;
  final int? issueNumber;
  final String? issueUrl;
  final String message;
  final bool isFallbackUrl;
}
```

### 2.3 UI 响应式设计
- `AppInfoDialog`：展示参数网格，提供“复制全部信息”动作。
- `FeedbackDialog`：采用 Material 3 对齐设计，包含分类胶囊切换、输入字段防空校验、提交状态转圈、成功结果展示卡片。
