#ifndef RUNNER_OS_CONTROLS_CHANNEL_H_
#define RUNNER_OS_CONTROLS_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <memory>

/// 注册 `com.deepcloud/os_controls` 通道：读取 Windows DWM 系统强调色并安全处理亮度降级。
std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
CreateOsControlsChannel(flutter::BinaryMessenger* messenger);

#endif  // RUNNER_OS_CONTROLS_CHANNEL_H_
