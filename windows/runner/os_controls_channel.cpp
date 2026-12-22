#include "os_controls_channel.h"

#include <windows.h>
#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <optional>

namespace {

/// 读取 Windows 当前系统强调色（HKCU\Software\Microsoft\Windows\DWM\AccentColor）。
/// 注册表以小端 ABGR DWORD 存储，转换为 Dart Color 可直接消费的不透明 ARGB。
std::optional<int64_t> QueryWindowsAccentColorArgb() {
  DWORD abgr = 0;
  DWORD size = sizeof(abgr);
  const LONG status = RegGetValueW(
      HKEY_CURRENT_USER,
      L"Software\\Microsoft\\Windows\\DWM",
      L"AccentColor",
      RRF_RT_REG_DWORD,
      nullptr,
      &abgr,
      &size);
  if (status != ERROR_SUCCESS || size != sizeof(DWORD)) {
    return std::nullopt;
  }
  const int64_t r = static_cast<int64_t>(abgr & 0xFF);
  const int64_t g = static_cast<int64_t>((abgr >> 8) & 0xFF);
  const int64_t b = static_cast<int64_t>((abgr >> 16) & 0xFF);
  return (int64_t{0xFF} << 24) | (r << 16) | (g << 8) | b;
}

}  // namespace

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
CreateOsControlsChannel(flutter::BinaryMessenger* messenger) {
  auto channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger,
      "com.deepcloud/os_controls",
      &flutter::StandardMethodCodec::GetInstance());

  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "getAccentColor") {
          const auto argb = QueryWindowsAccentColorArgb();
          if (argb.has_value()) {
            result->Success(flutter::EncodableValue(*argb));
          } else {
            result->Success(flutter::EncodableValue());
          }
          return;
        }
        if (call.method_name() == "getBrightness" || call.method_name() == "setBrightness") {
          // 桌面端物理背光交由 Dart 层护眼软遮罩（OsScreenDimmerOverlay）兜底。
          result->Error("UNSUPPORTED", "Desktop brightness handled by software dimmer", flutter::EncodableValue());
          return;
        }
        result->NotImplemented();
      });

  return channel;
}
