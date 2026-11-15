# DeepCloud 移动端 & 跨端 Flutter 功能回归测试目录 (`test/features/`)

> **铁律**：所有针对具体规则（如「云盘君.简」）、页面交互、原生桥接或同步链路编写的功能测试脚本，**测试完成后严禁删除**，统一归档于本目录（独立仓 `deepcloud-client` 同步至 `deepcloud-client/test/features/`）并随仓库一并提交。

## 目录组织规范

- 按功能模块或规则名称建立文件或子目录，文件后缀严格遵循 Dart 测试规范 **`*_test.dart`**：
  - `test/features/yun_pan_jun/<case>_test.dart`
  - `test/features/<feature_name>_feature_test.dart`
- 已有历史根目录测试（如 `test/cloud_disk_jun_page_test.dart`、`test/yun_pan_jun_search_real_test.dart`、`test/yun_pan_jun_vision_test.dart`）保持兼容；**所有新编写的功能测试脚本统一放入 `test/features/`**。
- 严禁将可复用的功能测试脚本命名为 `scratch_*` 或放在未入库临时目录中，也不得在验证通过后随手删除。

## 运行命令

在 `deepcloud-mobile/`（或 `deepcloud-client/`）目录下执行：

```bash
# 运行全部功能回归测试
flutter test test/features/

# 运行指定功能回归脚本
flutter test test/features/<feature_name>_feature_test.dart
```
