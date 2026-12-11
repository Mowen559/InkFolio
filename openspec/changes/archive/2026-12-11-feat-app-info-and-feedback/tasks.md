# 任务清单: feat-app-info-and-feedback

- [x] 1. 在 `pubspec.yaml` 中增加 `package_info_plus`、`device_info_plus` 与 `url_launcher` 依赖
- [x] 2. 实现跨平台设备与应用信息收集服务 (`lib/core/device/app_device_info_service.dart`)
- [x] 3. 实现对齐 Electron 规范的问题反馈服务 (`lib/core/feedback/app_feedback_service.dart`)
- [x] 4. 封装设置页应用与设备信息展示弹窗 (`lib/presentation/pages/sync/app_info_dialog.dart`)
- [x] 5. 封装多分类结构化问题反馈交互表单 (`lib/presentation/pages/sync/feedback_dialog.dart`)
- [x] 6. 在“多端协同与中枢设置”页面 (`lib/presentation/pages/sync_page.dart`) 中挂载新功能入口
- [x] 7. 编写设备信息与反馈服务的单元测试 (`test/features/app_device_info_test.dart` & `test/features/app_feedback_service_test.dart`)
- [x] 8. 运行单元测试并执行 `openspec validate --all` 门禁校验
- [x] 9. 登记契约台账条目 #471
- [x] 10. 支持工单附带截图上传（最多 3 张，基于 `file_picker`，支持直连上传 GitHub 仓库 Contents 与直链嵌入 Markdown）及 Fallback 浏览器确认交互优化
