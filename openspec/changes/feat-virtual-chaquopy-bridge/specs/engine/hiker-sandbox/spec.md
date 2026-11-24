# Capability: engine/hiker-sandbox

## ADDED Requirements

### Requirement: 目录型文件实体存在性检测
文件系统桥接器的 `__native_fileExist` MUST 正确判定目录类型实体的存在性。

#### Scenario: 探测扩展目录
- **GIVEN** 小程序调用 `fileExist("hiker://files/data/chaquopy/arm64-v8a")` 探测依赖目录
- **WHEN** 该物理路径存在且为目录实体
- **THEN** 系统 MUST 返回 `true`，不得因为不是常规文件而返回 `false`。
