#include "desktop_drop_clipboard_bridge.h"
#include "windows_shell_assoc_helper.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <algorithm>
#include <string>

namespace {

constexpr UINT kMaxDropFiles = 256;
constexpr UINT kWmCopyGlobalData = 0x0049;

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return std::string();
  const int size = WideCharToMultiByte(
      CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()),
      nullptr, 0, nullptr, nullptr);
  if (size <= 0) return std::string();
  std::string utf8(static_cast<size_t>(size), '\0');
  WideCharToMultiByte(
      CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()),
      utf8.data(), size, nullptr, nullptr);
  return utf8;
}

// 仅读取 HDROP 中的文件路径（UTF-8）。调用方负责释放生命周期：
// WM_DROPFILES 需调用 DragFinish(hDrop)；剪贴板 CF_HDROP 严禁调用 DragFinish。
flutter::EncodableList ExtractHdropPaths(HDROP hdrop) {
  flutter::EncodableList paths;
  if (!hdrop) return paths;
  const UINT total = DragQueryFileW(hdrop, 0xFFFFFFFF, nullptr, 0);
  const UINT count = std::min(total, kMaxDropFiles);
  paths.reserve(count);
  for (UINT i = 0; i < count; ++i) {
    const UINT len = DragQueryFileW(hdrop, i, nullptr, 0);
    if (len == 0) continue;
    std::wstring buf(len + 1, L'\0');
    const UINT written = DragQueryFileW(hdrop, i, buf.data(), len + 1);
    if (written == 0) continue;
    buf.resize(written);
    std::string utf8 = WideToUtf8(buf);
    if (!utf8.empty()) {
      paths.emplace_back(std::move(utf8));
    }
  }
  return paths;
}

flutter::EncodableList ReadClipboardHdrop(HWND hwnd) {
  if (!IsClipboardFormatAvailable(CF_HDROP)) {
    return flutter::EncodableList();
  }
  if (!OpenClipboard(hwnd)) {
    return flutter::EncodableList();
  }
  flutter::EncodableList paths;
  HANDLE handle = GetClipboardData(CF_HDROP);
  if (handle) {
    // 使用 GlobalLock 确保内存锁定有效（DragQueryFileW 可直接接受 HDROP）。
    if (GlobalLock(handle)) {
      paths = ExtractHdropPaths(reinterpret_cast<HDROP>(handle));
      GlobalUnlock(handle);
    }
  }
  CloseClipboard();
  return paths;
}

}  // namespace

DesktopDropClipboardBridge::DesktopDropClipboardBridge() = default;

DesktopDropClipboardBridge::~DesktopDropClipboardBridge() {
  Detach();
}

void DesktopDropClipboardBridge::Attach(HWND hwnd,
                                        flutter::BinaryMessenger* messenger) {
  Detach();
  hwnd_ = hwnd;
  if (!hwnd_ || !messenger) return;

  ChangeWindowMessageFilterEx(hwnd_, WM_DROPFILES, MSGFLT_ALLOW, nullptr);
  ChangeWindowMessageFilterEx(hwnd_, kWmCopyGlobalData, MSGFLT_ALLOW, nullptr);
  DragAcceptFiles(hwnd_, TRUE);

  // 默认自动幂等注册 HKCU「用墨海云笈打开」右键菜单与「打开方式」（不抢占默认程序，免用户手动开关）。
  if (!windows_shell_assoc::IsRegisteredForCurrentExe()) {
    windows_shell_assoc::RegisterForCurrentExe();
  }

  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "deepcloud/import_io",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "readClipboardFiles") {
          result->Success(flutter::EncodableValue(ReadClipboardHdrop(hwnd_)));
          return;
        }
        result->NotImplemented();
      });
}

void DesktopDropClipboardBridge::Detach() {
  if (hwnd_) {
    DragAcceptFiles(hwnd_, FALSE);
    hwnd_ = nullptr;
  }
  channel_.reset();
}

bool DesktopDropClipboardBridge::HandleWindowMessage(UINT message,
                                                     WPARAM wparam,
                                                     LPARAM /*lparam*/) {
  if (message != WM_DROPFILES) return false;
  HDROP hdrop = reinterpret_cast<HDROP>(wparam);
  flutter::EncodableList paths = ExtractHdropPaths(hdrop);
  DragFinish(hdrop);
  if (!paths.empty() && channel_) {
    channel_->InvokeMethod(
        "onFilesDropped",
        std::make_unique<flutter::EncodableValue>(std::move(paths)));
  }
  return true;
}
