#include "flutter_window.h"

#include <algorithm>
#include <cmath>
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

  desktop_lyric_window_ = std::make_unique<DesktopLyricWindow>();
  desktop_lyric_window_->Attach(flutter_controller_->engine()->messenger());
  drop_clipboard_bridge_ = std::make_unique<DesktopDropClipboardBridge>();
  drop_clipboard_bridge_->Attach(GetHandle(), flutter_controller_->engine()->messenger());
  smtc_bridge_ = std::make_unique<WindowsSmtcBridge>();
  smtc_bridge_->Attach(GetHandle(), flutter_controller_->engine()->messenger());
  os_controls_channel_ = CreateOsControlsChannel(flutter_controller_->engine()->messenger());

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
          const int custom_min_w = read_int("minWidth", min_width_logical_);
          const int custom_min_h = read_int("minHeight", min_height_logical_);
          UINT dpi = GetDpiForWindow(hwnd);
          double scale = (is_logical && dpi > 0) ? (static_cast<double>(dpi) / 96.0) : 1.0;
          double min_scale = (dpi > 0) ? (static_cast<double>(dpi) / 96.0) : 1.0;
          if (is_logical) {
            w = static_cast<int>(std::lround(w * scale));
            h = static_cast<int>(std::lround(h * scale));
          }
          const int min_w = static_cast<int>(std::lround(std::max(120, custom_min_w) * min_scale));
          const int min_h = static_cast<int>(std::lround(std::max(90, custom_min_h) * min_scale));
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
        } else if (call.method_name() == "setWindowConstraints") {
          HWND hwnd = GetHandle();
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          if (args) {
            auto read_num = [&](const char* key, double fallback) -> double {
              auto it = args->find(flutter::EncodableValue(key));
              if (it == args->end()) return fallback;
              if (const auto* v = std::get_if<double>(&it->second)) return *v;
              if (const auto* v = std::get_if<int>(&it->second)) return static_cast<double>(*v);
              if (const auto* v = std::get_if<int64_t>(&it->second)) return static_cast<double>(*v);
              return fallback;
            };
            aspect_ratio_ = read_num("aspectRatio", 0.0);
            min_width_logical_ = std::max(120, static_cast<int>(std::lround(read_num("minWidth", 320.0))));
            min_height_logical_ = std::max(90, static_cast<int>(std::lround(read_num("minHeight", 420.0))));
          }
          result->Success(flutter::EncodableValue(hwnd != nullptr));
        } else if (call.method_name() == "setWindowOpacity") {
          HWND hwnd = GetHandle();
          double opacity = 1.0;
          if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = args->find(flutter::EncodableValue("opacity"));
            if (it != args->end()) {
              if (const auto* vd = std::get_if<double>(&it->second)) opacity = *vd;
              else if (const auto* vi = std::get_if<int>(&it->second)) opacity = static_cast<double>(*vi);
              else if (const auto* v64 = std::get_if<int64_t>(&it->second)) opacity = static_cast<double>(*v64);
            }
          }
          opacity = std::clamp(opacity, 0.25, 1.0);
          if (hwnd) {
            LONG ex = GetWindowLong(hwnd, GWL_EXSTYLE);
            if (opacity < 0.999) {
              if ((ex & WS_EX_LAYERED) == 0) {
                SetWindowLong(hwnd, GWL_EXSTYLE, ex | WS_EX_LAYERED);
              }
              BYTE alpha = static_cast<BYTE>(std::lround(opacity * 255.0));
              SetLayeredWindowAttributes(hwnd, 0, alpha, LWA_ALPHA);
            } else if ((ex & WS_EX_LAYERED) != 0) {
              SetLayeredWindowAttributes(hwnd, 0, 255, LWA_ALPHA);
              SetWindowLong(hwnd, GWL_EXSTYLE, ex & ~WS_EX_LAYERED);
            }
          }
          result->Success(flutter::EncodableValue(hwnd != nullptr));
        } else if (call.method_name() == "registerBossHotKey") {
          HWND hwnd = GetHandle();
          bool ok = false;
          std::string label;
          if (hwnd) {
            RegisterDefaultBossHotKey(hwnd, &ok, &label);
          }
          flutter::EncodableMap resp;
          resp[flutter::EncodableValue("registered")] = flutter::EncodableValue(ok);
          resp[flutter::EncodableValue("label")] = flutter::EncodableValue(label);
          result->Success(flutter::EncodableValue(resp));
        } else if (call.method_name() == "unregisterBossHotKey") {
          HWND hwnd = GetHandle();
          if (hwnd) UnregisterBossHotKey(hwnd);
          result->Success(flutter::EncodableValue(true));
        } else if (call.method_name() == "restoreWindow") {
          HWND hwnd = GetHandle();
          if (hwnd) {
            if (IsIconic(hwnd)) {
              ShowWindow(hwnd, SW_RESTORE);
            } else {
              ShowWindow(hwnd, SW_SHOW);
            }
            SetForegroundWindow(hwnd);
          }
          result->Success(flutter::EncodableValue(hwnd != nullptr));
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
      is_corner_rounding_enabled_ = false;
      ApplyWindowCorners(hwnd, false);
      SetWindowPos(hwnd, HWND_TOP, mi.rcMonitor.left, mi.rcMonitor.top,
                   mi.rcMonitor.right - mi.rcMonitor.left,
                   mi.rcMonitor.bottom - mi.rcMonitor.top,
                   SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
      is_fullscreen_ = true;
    }
  } else {
    SetWindowLong(hwnd, GWL_STYLE, saved_style_);
    is_corner_rounding_enabled_ = true;
    ApplyWindowCorners(hwnd, true);
    SetWindowPos(hwnd, nullptr, saved_rect_.left, saved_rect_.top,
                 saved_rect_.right - saved_rect_.left,
                 saved_rect_.bottom - saved_rect_.top,
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
    is_fullscreen_ = false;
  }
}

void FlutterWindow::ApplyAspectRatioToSizingRect(
    WPARAM edge, RECT* rect, HWND hwnd) const {
  if (!rect || aspect_ratio_ <= 0.0) return;
  UINT dpi = GetDpiForWindow(hwnd);
  double scale = dpi > 0 ? (static_cast<double>(dpi) / 96.0) : 1.0;
  int min_w = static_cast<int>(std::lround(min_width_logical_ * scale));
  int min_h = static_cast<int>(std::lround(min_height_logical_ * scale));
  int max_w = 4096;
  int max_h = 4096;
  MONITORINFO mi = {sizeof(mi)};
  if (GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &mi)) {
    max_w = std::max(min_w, static_cast<int>(mi.rcWork.right - mi.rcWork.left));
    max_h = std::max(min_h, static_cast<int>(mi.rcWork.bottom - mi.rcWork.top));
  }

  int w = rect->right - rect->left;
  int h = rect->bottom - rect->top;
  if (edge == WMSZ_TOP || edge == WMSZ_BOTTOM) {
    h = std::clamp(h, min_h, max_h);
    w = std::clamp(static_cast<int>(std::lround(h * aspect_ratio_)), min_w, max_w);
    h = static_cast<int>(std::lround(w / aspect_ratio_));
    if (edge == WMSZ_TOP) rect->top = rect->bottom - h;
    else rect->bottom = rect->top + h;
    rect->right = rect->left + w;
    return;
  }

  w = std::clamp(w, min_w, max_w);
  h = static_cast<int>(std::lround(w / aspect_ratio_));
  if (h < min_h) {
    h = min_h;
    w = static_cast<int>(std::lround(h * aspect_ratio_));
  } else if (h > max_h) {
    h = max_h;
    w = static_cast<int>(std::lround(h * aspect_ratio_));
  }
  if (edge == WMSZ_LEFT || edge == WMSZ_TOPLEFT || edge == WMSZ_BOTTOMLEFT) {
    rect->left = rect->right - w;
  } else {
    rect->right = rect->left + w;
  }
  if (edge == WMSZ_TOPLEFT || edge == WMSZ_TOPRIGHT) {
    rect->top = rect->bottom - h;
  } else {
    rect->bottom = rect->top + h;
  }
}

void FlutterWindow::RegisterDefaultBossHotKey(HWND hwnd,
                                              bool* out_ok,
                                              std::string* out_label) {
  static constexpr int kBossHotKeyId = 0xDC01;
  UnregisterBossHotKey(hwnd);
  struct Candidate {
    UINT mods;
    UINT vk;
    const char* label;
  };
  constexpr Candidate kCandidates[] = {
      {MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'B', "Ctrl+Alt+B"},
      {MOD_ALT | MOD_SHIFT | MOD_NOREPEAT, 'B', "Alt+Shift+B"},
      {MOD_CONTROL | MOD_SHIFT | MOD_NOREPEAT, 'B', "Ctrl+Shift+B"},
  };
  for (const auto& c : kCandidates) {
    if (RegisterHotKey(hwnd, kBossHotKeyId, c.mods, c.vk)) {
      boss_hotkey_registered_ = true;
      if (out_ok) *out_ok = true;
      if (out_label) *out_label = c.label;
      return;
    }
  }
  if (out_ok) *out_ok = false;
  if (out_label) *out_label = "";
}

void FlutterWindow::UnregisterBossHotKey(HWND hwnd) {
  static constexpr int kBossHotKeyId = 0xDC01;
  if (boss_hotkey_registered_ && hwnd) {
    UnregisterHotKey(hwnd, kBossHotKeyId);
    boss_hotkey_registered_ = false;
  }
}

void FlutterWindow::OnDestroy() {
  UnregisterBossHotKey(GetHandle());
  if (smtc_bridge_) {
    smtc_bridge_->Detach();
    smtc_bridge_.reset();
  }
  if (drop_clipboard_bridge_) {
    drop_clipboard_bridge_->Detach();
    drop_clipboard_bridge_.reset();
  }
  if (desktop_lyric_window_) {
    desktop_lyric_window_->Detach();
    desktop_lyric_window_.reset();
  }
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
    case WM_GETMINMAXINFO: {
      if (min_width_logical_ > 0 && min_height_logical_ > 0) {
        auto* mmi = reinterpret_cast<MINMAXINFO*>(lparam);
        UINT dpi = GetDpiForWindow(hwnd);
        double scale = dpi > 0 ? (static_cast<double>(dpi) / 96.0) : 1.0;
        mmi->ptMinTrackSize.x = static_cast<LONG>(std::lround(min_width_logical_ * scale));
        mmi->ptMinTrackSize.y = static_cast<LONG>(std::lround(min_height_logical_ * scale));
        return 0;
      }
      break;
    }
    case WM_SIZING: {
      if (!is_fullscreen_ && aspect_ratio_ > 0.0) {
        ApplyAspectRatioToSizingRect(wparam, reinterpret_cast<RECT*>(lparam), hwnd);
        return TRUE;
      }
      break;
    }
    case WM_EXITSIZEMOVE: {
      if (!is_fullscreen_ && aspect_ratio_ > 0.0 && window_channel_) {
        RECT cur = {0, 0, 0, 0};
        if (GetWindowRect(hwnd, &cur)) {
          flutter::EncodableMap bounds;
          bounds[flutter::EncodableValue("x")] = flutter::EncodableValue(static_cast<int>(cur.left));
          bounds[flutter::EncodableValue("y")] = flutter::EncodableValue(static_cast<int>(cur.top));
          bounds[flutter::EncodableValue("width")] = flutter::EncodableValue(static_cast<int>(cur.right - cur.left));
          bounds[flutter::EncodableValue("height")] = flutter::EncodableValue(static_cast<int>(cur.bottom - cur.top));
          window_channel_->InvokeMethod(
              "onWindowBoundsCommitted",
              std::make_unique<flutter::EncodableValue>(bounds));
        }
      }
      break;
    }
    case WM_HOTKEY: {
      static constexpr int kBossHotKeyId = 0xDC01;
      if (wparam == kBossHotKeyId && window_channel_) {
        window_channel_->InvokeMethod(
            "onBossKey", std::make_unique<flutter::EncodableValue>());
        return 0;
      }
      break;
    }
    default: {
      if (drop_clipboard_bridge_ &&
          drop_clipboard_bridge_->HandleWindowMessage(message, wparam, lparam)) {
        return 0;
      }
      if (smtc_bridge_ && smtc_bridge_->HandleWindowMessage(message, wparam, lparam)) {
        return 0;
      }
      break;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
