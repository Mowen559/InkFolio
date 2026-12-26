#ifndef RUNNER_DESKTOP_DROP_CLIPBOARD_BRIDGE_H_
#define RUNNER_DESKTOP_DROP_CLIPBOARD_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

// 桌面端零依赖拖拽文件（WM_DROPFILES）与剪贴板文件（CF_HDROP）桥接。
// 通过 `deepcloud/import_io` 通道与 Dart 层 `DesktopFileDropBridge` 通信。
class DesktopDropClipboardBridge {
 public:
  DesktopDropClipboardBridge();
  ~DesktopDropClipboardBridge();

  void Attach(HWND hwnd, flutter::BinaryMessenger* messenger);
  void Detach();
  bool HandleWindowMessage(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  HWND hwnd_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_DESKTOP_DROP_CLIPBOARD_BRIDGE_H_
