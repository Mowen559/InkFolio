#ifndef RUNNER_WINDOWS_SMTC_BRIDGE_H_
#define RUNNER_WINDOWS_SMTC_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <windows.media.h>
#include <wrl/client.h>

#include <memory>
#include <string>

// Windows 原生系统媒体传输控制 (SMTC) 无异常 WRL COM 桥接
// 挂载 `deepcloud/agent` 接收 `updateMediaSession` 并通过 `onMediaCommand` 回传媒体控制按钮
class WindowsSmtcBridge {
 public:
  static constexpr UINT kWmSmtcCommand = WM_APP + 0x512;

  WindowsSmtcBridge();
  ~WindowsSmtcBridge();

  void Attach(HWND hwnd, flutter::BinaryMessenger* messenger);
  void Detach();
  bool HandleWindowMessage(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  void EnsureSmtcInitialized();
  void UpdateSession(const flutter::EncodableMap& args);
  void DispatchCommandToDart(int button_id);

  HWND hwnd_ = nullptr;
  bool ro_initialized_ = false;
  EventRegistrationToken button_token_{};
  Microsoft::WRL::ComPtr<ABI::Windows::Media::ISystemMediaTransportControls> smtc_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> agent_channel_;
};

#endif  // RUNNER_WINDOWS_SMTC_BRIDGE_H_
