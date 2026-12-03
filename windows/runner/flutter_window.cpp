#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "deepcloud/window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "setFullscreen") {
          bool fullscreen = false;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = args->find(flutter::EncodableValue("fullscreen"));
            if (it != args->end()) {
              if (const auto* val = std::get_if<bool>(&it->second)) {
                fullscreen = *val;
              }
            }
          }
          SetFullscreen(fullscreen);
          result->Success(flutter::EncodableValue(is_fullscreen_));
        } else if (call.method_name() == "isFullscreen") {
          result->Success(flutter::EncodableValue(is_fullscreen_));
        } else if (call.method_name() == "minimize") {
          HWND hwnd = GetHandle();
          if (hwnd) {
            ShowWindow(hwnd, SW_MINIMIZE);
          }
          result->Success(flutter::EncodableValue(true));
        } else if (call.method_name() == "maximize") {
          HWND hwnd = GetHandle();
          if (hwnd) {
            if (IsZoomed(hwnd)) {
              ShowWindow(hwnd, SW_RESTORE);
            } else {
              ShowWindow(hwnd, SW_MAXIMIZE);
            }
          }
          result->Success(flutter::EncodableValue(hwnd && IsZoomed(hwnd) != 0));
        } else if (call.method_name() == "isMaximized") {
          HWND hwnd = GetHandle();
          result->Success(flutter::EncodableValue(hwnd && IsZoomed(hwnd) != 0));
        } else if (call.method_name() == "close") {
          HWND hwnd = GetHandle();
          if (hwnd) {
            PostMessage(hwnd, WM_CLOSE, 0, 0);
          }
          result->Success(flutter::EncodableValue(true));
        } else if (call.method_name() == "startDragging") {
          HWND hwnd = GetHandle();
          if (hwnd) {
            ReleaseCapture();
            SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
          }
          result->Success(flutter::EncodableValue(true));
        } else if (call.method_name() == "setAlwaysOnTop") {
          bool always_on_top = false;
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          if (args) {
            auto it = args->find(flutter::EncodableValue("alwaysOnTop"));
            if (it != args->end()) {
              if (const auto* val = std::get_if<bool>(&it->second)) {
                always_on_top = *val;
              }
            }
          }
          HWND hwnd = GetHandle();
          if (hwnd) {
            SetWindowPos(hwnd, always_on_top ? HWND_TOPMOST : HWND_NOTOPMOST,
                         0, 0, 0, 0,
                         SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
          }
          result->Success(flutter::EncodableValue(hwnd != nullptr && always_on_top));
        } else if (call.method_name() == "getWindowBounds") {
          HWND hwnd = GetHandle();
          RECT rect = {0, 0, 0, 0};
          if (hwnd && GetWindowRect(hwnd, &rect)) {
            flutter::EncodableMap bounds;
            bounds[flutter::EncodableValue("x")] = flutter::EncodableValue(static_cast<int>(rect.left));
            bounds[flutter::EncodableValue("y")] = flutter::EncodableValue(static_cast<int>(rect.top));
            bounds[flutter::EncodableValue("width")] = flutter::EncodableValue(static_cast<int>(rect.right - rect.left));
            bounds[flutter::EncodableValue("height")] = flutter::EncodableValue(static_cast<int>(rect.bottom - rect.top));
            result->Success(flutter::EncodableValue(bounds));
          } else {
            result->Success(flutter::EncodableValue());
          }
        } else if (call.method_name() == "setWindowBounds") {
          HWND hwnd = GetHandle();
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          if (!hwnd || !args) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          auto read_int = [&](const char* key, int fallback) -> int {
            auto it = args->find(flutter::EncodableValue(key));
            if (it == args->end()) return fallback;
            if (const auto* v = std::get_if<int>(&it->second)) return *v;
            if (const auto* v = std::get_if<int64_t>(&it->second)) return static_cast<int>(*v);
            if (const auto* v = std::get_if<double>(&it->second)) return static_cast<int>(*v);
            return fallback;
          };
          auto read_bool = [&](const char* key, bool fallback) -> bool {
            auto it = args->find(flutter::EncodableValue(key));
            if (it == args->end()) return fallback;
            if (const auto* v = std::get_if<bool>(&it->second)) return *v;
            return fallback;
          };
          if (IsZoomed(hwnd)) {
            ShowWindow(hwnd, SW_RESTORE);
          }
          RECT cur = {0, 0, 0, 0};
          GetWindowRect(hwnd, &cur);
          int w = read_int("width", cur.right - cur.left);
          int h = read_int("height", cur.bottom - cur.top);
          int x = read_int("x", cur.left);
          int y = read_int("y", cur.top);
          const bool is_logical = read_bool("isLogical", false);
          UINT dpi = GetDpiForWindow(hwnd);
          double scale = (is_logical && dpi > 0) ? (static_cast<double>(dpi) / 96.0) : 1.0;
          if (is_logical) {
            w = static_cast<int>(w * scale);
            h = static_cast<int>(h * scale);
          }
          const int min_w = static_cast<int>(320 * (dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0));
          const int min_h = static_cast<int>(420 * (dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0));
          MONITORINFO mi = {sizeof(mi)};
          if (GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &mi)) {
            int max_w = mi.rcWork.right - mi.rcWork.left;
            int max_h = mi.rcWork.bottom - mi.rcWork.top;
            if (w > max_w) w = max_w;
            if (h > max_h) h = max_h;
            if (w < min_w) w = min_w;
            if (h < min_h) h = min_h;
            if (x < mi.rcWork.left) x = mi.rcWork.left;
            if (y < mi.rcWork.top) y = mi.rcWork.top;
            if (x + w > mi.rcWork.right) x = mi.rcWork.right - w;
            if (y + h > mi.rcWork.bottom) y = mi.rcWork.bottom - h;
          }
          BOOL ok = SetWindowPos(hwnd, nullptr, x, y, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
          result->Success(flutter::EncodableValue(ok != 0));
        } else {
          result->NotImplemented();
        }
      });

  this->Show();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::SetFullscreen(bool fullscreen) {
  HWND hwnd = GetHandle();
  if (!hwnd || fullscreen == is_fullscreen_) {
    return;
  }

  if (fullscreen) {
    saved_style_ = GetWindowLong(hwnd, GWL_STYLE);
    GetWindowRect(hwnd, &saved_rect_);
    MONITORINFO mi = {sizeof(mi)};
    if (GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &mi)) {
      SetWindowLong(hwnd, GWL_STYLE, saved_style_ & ~WS_OVERLAPPEDWINDOW);
      SetWindowPos(hwnd, HWND_TOP, mi.rcMonitor.left, mi.rcMonitor.top,
                   mi.rcMonitor.right - mi.rcMonitor.left,
                   mi.rcMonitor.bottom - mi.rcMonitor.top,
                   SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
      is_fullscreen_ = true;
    }
  } else {
    SetWindowLong(hwnd, GWL_STYLE, saved_style_);
    SetWindowPos(hwnd, nullptr, saved_rect_.left, saved_rect_.top,
                 saved_rect_.right - saved_rect_.left,
                 saved_rect_.bottom - saved_rect_.top,
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
    is_fullscreen_ = false;
  }
}

void FlutterWindow::OnDestroy() {
  window_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
