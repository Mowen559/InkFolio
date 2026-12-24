#include "desktop_lyric_window.h"

#include <gdiplus.h>
#include <shellapi.h>
#include <algorithm>
#include <cmath>

namespace {
constexpr wchar_t kLyricClassName[] = L"DEEPCLOUD_DESKTOP_LYRIC_WND";
constexpr UINT_PTR kTimerDockSync = 1;
constexpr UINT kMenuToggleLock = 1001;
constexpr UINT kMenuTogglePlay = 1002;
constexpr UINT kMenuPrev = 1003;
constexpr UINT kMenuNext = 1004;
constexpr UINT kMenuResetPos = 1005;
constexpr UINT kMenuClose = 1006;
constexpr int kButtonCount = 4;  // prev, play/pause, next, favorite

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) return L"";
  int len = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, nullptr, 0);
  if (len <= 1) return L"";
  std::wstring out(static_cast<size_t>(len - 1), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, &out[0], len);
  return out;
}

std::wstring ReadMapString(const flutter::EncodableMap& args, const char* key) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return L"";
  if (const auto* s = std::get_if<std::string>(&it->second)) return Utf16FromUtf8(*s);
  return L"";
}

bool ReadMapBool(const flutter::EncodableMap& args, const char* key, bool fallback) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return fallback;
  if (const auto* v = std::get_if<bool>(&it->second)) return *v;
  return fallback;
}

double ReadMapDouble(const flutter::EncodableMap& args, const char* key, double fallback) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return fallback;
  if (const auto* vd = std::get_if<double>(&it->second)) return *vd;
  if (const auto* vi = std::get_if<int>(&it->second)) return static_cast<double>(*vi);
  if (const auto* v64 = std::get_if<int64_t>(&it->second)) return static_cast<double>(*v64);
  return fallback;
}

int ReadMapInt(const flutter::EncodableMap& args, const char* key, int fallback) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return fallback;
  if (const auto* vi = std::get_if<int>(&it->second)) return *vi;
  if (const auto* v64 = std::get_if<int64_t>(&it->second)) return static_cast<int>(*v64);
  if (const auto* vd = std::get_if<double>(&it->second)) return static_cast<int>(std::lround(*vd));
  return fallback;
}

bool IsSystemTaskbarLight() {
  DWORD value = 0;
  DWORD size = sizeof(value);
  LSTATUS status = RegGetValueW(
      HKEY_CURRENT_USER,
      L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
      L"SystemUsesLightTheme", RRF_RT_REG_DWORD, nullptr, &value, &size);
  return status == ERROR_SUCCESS && value == 1;
}

void AddRoundRect(Gdiplus::GraphicsPath& path, float x, float y, float w, float h, float r) {
  float d = r * 2.0f;
  path.AddArc(x, y, d, d, 180, 90);
  path.AddArc(x + w - d, y, d, d, 270, 90);
  path.AddArc(x + w - d, y + h - d, d, d, 0, 90);
  path.AddArc(x, y + h - d, d, d, 90, 90);
  path.CloseFigure();
}

void DrawHeartOutlineOrFill(Gdiplus::Graphics& g, float cx, float cy, bool filled,
                            const Gdiplus::Color& color) {
  Gdiplus::GraphicsPath path;
  path.AddBezier(cx, cy + 5.8f, cx - 7.8f, cy + 1.0f, cx - 7.8f, cy - 6.0f, cx - 3.2f, cy - 6.0f);
  path.AddBezier(cx - 3.2f, cy - 6.0f, cx - 0.8f, cy - 6.0f, cx, cy - 4.0f, cx, cy - 3.0f);
  path.AddBezier(cx, cy - 3.0f, cx, cy - 4.0f, cx + 0.8f, cy - 6.0f, cx + 3.2f, cy - 6.0f);
  path.AddBezier(cx + 3.2f, cy - 6.0f, cx + 7.8f, cy - 6.0f, cx + 7.8f, cy + 1.0f, cx, cy + 5.8f);
  path.CloseFigure();
  if (filled) {
    Gdiplus::SolidBrush brush(color);
    g.FillPath(&brush, &path);
  } else {
    Gdiplus::Pen pen(color, 1.4f);
    pen.SetLineJoin(Gdiplus::LineJoinRound);
    g.DrawPath(&pen, &path);
  }
}

void DrawMinimalIcon(Gdiplus::Graphics& g, int btn_idx, bool is_playing, bool is_fav,
                     float bx, float by, float size, const Gdiplus::Color& color) {
  float cx = bx + size * 0.5f;
  float cy = by + size * 0.5f;
  Gdiplus::Pen pen(color, 1.45f);
  pen.SetLineJoin(Gdiplus::LineJoinRound);
  pen.SetStartCap(Gdiplus::LineCapRound);
  pen.SetEndCap(Gdiplus::LineCapRound);

  if (btn_idx == 0) {  // |<
    g.DrawLine(&pen, cx - 5.0f, cy - 5.8f, cx - 5.0f, cy + 5.8f);
    Gdiplus::PointF pts[3] = {{cx + 5.0f, cy - 5.8f}, {cx + 5.0f, cy + 5.8f}, {cx - 2.6f, cy}};
    g.DrawPolygon(&pen, pts, 3);
    return;
  }
  if (btn_idx == 1) {  // play / pause outline
    if (is_playing) {
      g.DrawLine(&pen, cx - 3.0f, cy - 5.8f, cx - 3.0f, cy + 5.8f);
      g.DrawLine(&pen, cx + 3.0f, cy - 5.8f, cx + 3.0f, cy + 5.8f);
    } else {
      Gdiplus::PointF pts[3] = {{cx - 4.0f, cy - 6.0f}, {cx - 4.0f, cy + 6.0f}, {cx + 5.2f, cy}};
      g.DrawPolygon(&pen, pts, 3);
    }
    return;
  }
  if (btn_idx == 2) {  // >|
    Gdiplus::PointF pts[3] = {{cx - 5.0f, cy - 5.8f}, {cx - 5.0f, cy + 5.8f}, {cx + 2.6f, cy}};
    g.DrawPolygon(&pen, pts, 3);
    g.DrawLine(&pen, cx + 5.0f, cy - 5.8f, cx + 5.0f, cy + 5.8f);
    return;
  }
  DrawHeartOutlineOrFill(g, cx, cy + 0.5f, is_fav,
                         is_fav ? Gdiplus::Color(245, 240, 72, 96) : color);
}

void DrawBrandBadge(Gdiplus::Graphics& g, float x, float y, float size, bool light_theme) {
  Gdiplus::GraphicsPath box;
  AddRoundRect(box, x, y, size, size, 6.0f);
  Gdiplus::SolidBrush bg(light_theme ? Gdiplus::Color(220, 48, 52, 60)
                                     : Gdiplus::Color(225, 42, 46, 56));
  g.FillPath(&bg, &box);
  Gdiplus::Pen ring(Gdiplus::Color(165, 200, 208, 224), 1.1f);
  g.DrawEllipse(&ring, x + 3.5f, y + 3.5f, size - 7.0f, size - 7.0f);
  Gdiplus::FontFamily fam(L"Microsoft YaHei UI");
  Gdiplus::Font font(&fam, size * 0.44f, Gdiplus::FontStyleBoldItalic, Gdiplus::UnitPixel);
  Gdiplus::StringFormat fmt;
  fmt.SetAlignment(Gdiplus::StringAlignmentCenter);
  fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
  Gdiplus::SolidBrush txt(Gdiplus::Color(235, 225, 232, 244));
  g.DrawString(L"M", -1, &font, Gdiplus::RectF(x, y + 0.5f, size, size), &fmt, &txt);
}
}  // namespace

DesktopLyricWindow::DesktopLyricWindow() {
  Gdiplus::GdiplusStartupInput input;
  Gdiplus::GdiplusStartup(&gdiplus_token_, &input, nullptr);
}

DesktopLyricWindow::~DesktopLyricWindow() {
  Detach();
  if (gdiplus_token_ != 0) {
    Gdiplus::GdiplusShutdown(gdiplus_token_);
    gdiplus_token_ = 0;
  }
}

void DesktopLyricWindow::Attach(flutter::BinaryMessenger* messenger) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "deepcloud/desktop_lyric", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
        if (call.method_name() == "updateLyricState" && args) {
          ApplyState(*args);
          result->Success(flutter::EncodableValue(true));
        } else if (call.method_name() == "hideLyricWindow") {
          HideWindow();
          result->Success(flutter::EncodableValue(true));
        } else {
          result->NotImplemented();
        }
      });
}

void DesktopLyricWindow::Detach() {
  HideWindow();
  if (hwnd_) {
    DestroyWindow(hwnd_);
    hwnd_ = nullptr;
  }
  channel_.reset();
}

void DesktopLyricWindow::EnsureCreated() {
  if (hwnd_) return;
  WNDCLASSEXW wc{};
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = WndProc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
  wc.lpszClassName = kLyricClassName;
  RegisterClassExW(&wc);
  DWORD ex = WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE;
  hwnd_ = CreateWindowExW(ex, kLyricClassName, L"DeepCloud Taskbar Lyric",
                          WS_POPUP, 0, 0, width_, height_, nullptr, nullptr,
                          wc.hInstance, this);
}

bool DesktopLyricWindow::ResolveTaskbarPlacement(
    int* out_x, int* out_y, int* out_w, int* out_h, bool* out_occluded) const {
  *out_occluded = false;
  QUERY_USER_NOTIFICATION_STATE quns = QUNS_ACCEPTS_NOTIFICATIONS;
  if (SUCCEEDED(SHQueryUserNotificationState(&quns)) &&
      (quns == QUNS_BUSY || quns == QUNS_RUNNING_D3D_FULL_SCREEN)) {
    *out_occluded = true;
    return false;
  }
  HWND taskbar = FindWindowW(L"Shell_TrayWnd", nullptr);
  RECT tb{};
  if (!taskbar || !IsWindowVisible(taskbar) || !GetWindowRect(taskbar, &tb)) {
    *out_occluded = true;
    return false;
  }
  int tb_w = static_cast<int>(tb.right - tb.left);
  int tb_h = static_cast<int>(tb.bottom - tb.top);
  if (tb_w < 120 || tb_h < 20) {
    *out_occluded = true;
    return false;
  }
  if (tb_w >= tb_h) {
    int bar_h = std::clamp(tb_h - 6, 30, 42);
    int bar_w = std::clamp(static_cast<int>(tb_w * 0.23), 260, 380);
    int bar_y = static_cast<int>(tb.top) + (tb_h - bar_h) / 2;
    HWND tray = FindWindowExW(taskbar, nullptr, L"TrayNotifyWnd", nullptr);
    RECT tray_r{};
    bool has_tray = tray && GetWindowRect(tray, &tray_r) && tray_r.left > tb.left + 80;
    int default_x = has_tray ? static_cast<int>(tray_r.left) - bar_w - 8
                             : static_cast<int>(tb.right) - bar_w - 220;
    int min_x = static_cast<int>(tb.left) + 8;
    int max_x = has_tray ? std::max(min_x, static_cast<int>(tray_r.left) - bar_w - 6)
                         : std::max(min_x, static_cast<int>(tb.right) - bar_w - 8);
    bool valid_custom = pos_x_ >= min_x && pos_x_ <= max_x &&
                        pos_y_ >= tb.top - 12 && pos_y_ <= tb.bottom + 12;
    *out_x = valid_custom ? std::clamp(pos_x_, min_x, max_x) : std::clamp(default_x, min_x, max_x);
    *out_y = bar_y;
    *out_w = bar_w;
    *out_h = bar_h;
    return true;
  }
  *out_w = std::clamp(tb_w - 4, 180, 320);
  *out_h = 38;
  *out_x = static_cast<int>(tb.left) + (tb_w - *out_w) / 2;
  *out_y = static_cast<int>(tb.bottom) - *out_h - 48;
  return true;
}

void DesktopLyricWindow::ApplyState(const flutter::EncodableMap& args) {
  primary_ = ReadMapString(args, "primary");
  secondary_ = ReadMapString(args, "secondary");
  is_playing_ = ReadMapBool(args, "isPlaying", false);
  is_favorite_ = ReadMapBool(args, "isFavorite", false);
  locked_ = ReadMapBool(args, "locked", false);
  taskbar_mode_ = ReadMapBool(args, "taskbarMode", true);
  line_progress_ = std::clamp(ReadMapDouble(args, "lineProgress", 0.0), 0.0, 1.0);
  accent_argb_ = ReadMapInt(args, "accentColor", 0xFF1677FF);
  opacity_ = std::clamp(ReadMapDouble(args, "opacity", 0.92), 0.35, 1.0);
  font_size_ = std::clamp(ReadMapDouble(args, "fontSize", 22.0), 16.0, 36.0);
  visible_ = ReadMapBool(args, "visible", false);
  int req_x = ReadMapInt(args, "x", -2);
  int req_y = ReadMapInt(args, "y", -2);
  if (req_x == -1 && req_y == -1) {
    pos_x_ = -1;
    pos_y_ = -1;
  } else if (req_x >= 0 && req_y >= 0) {
    pos_x_ = req_x;
    pos_y_ = req_y;
  }
  if (!visible_) {
    HideWindow();
    return;
  }
  EnsureCreated();
  UpdateClickThroughStyle();
  SetTimer(hwnd_, kTimerDockSync, 500, nullptr);
  SyncTaskbarPlacement(true);
}

void DesktopLyricWindow::SyncTaskbarPlacement(bool force_render) {
  if (!hwnd_ || !visible_) return;
  int nx = pos_x_, ny = pos_y_, nw = width_, nh = height_;
  bool occluded = false;
  if (!ResolveTaskbarPlacement(&nx, &ny, &nw, &nh, &occluded) || occluded) {
    if (!occluded_) {
      occluded_ = true;
      ShowWindow(hwnd_, SW_HIDE);
    }
    return;
  }
  bool light = IsSystemTaskbarLight();
  bool changed = occluded_ || nx != pos_x_ || ny != pos_y_ || nw != width_ || nh != height_ || light != light_theme_;
  occluded_ = false;
  light_theme_ = light;
  pos_x_ = nx;
  pos_y_ = ny;
  width_ = nw;
  height_ = nh;
  SetWindowPos(hwnd_, HWND_TOPMOST, pos_x_, pos_y_, width_, height_,
               SWP_NOACTIVATE | SWP_SHOWWINDOW);
  if (force_render || changed) Render();
}

void DesktopLyricWindow::HideWindow() {
  visible_ = false;
  occluded_ = false;
  hovering_bar_ = false;
  hovered_btn_ = -1;
  pressed_btn_ = -1;
  if (hwnd_) {
    KillTimer(hwnd_, kTimerDockSync);
    ShowWindow(hwnd_, SW_HIDE);
  }
}

void DesktopLyricWindow::UpdateClickThroughStyle() {
  if (!hwnd_) return;
  LONG_PTR ex = GetWindowLongPtrW(hwnd_, GWL_EXSTYLE);
  ex &= ~static_cast<LONG_PTR>(WS_EX_TRANSPARENT);
  SetWindowLongPtrW(hwnd_, GWL_EXSTYLE, ex);
}

int DesktopLyricWindow::HitTestButton(int client_x, int client_y) const {
  if (!hovering_bar_) return -1;
  const float badge_size = std::clamp(static_cast<float>(height_ - 12), 20.0f, 24.0f);
  const float step = 30.0f;
  const float start_x = static_cast<float>(width_) - badge_size - 16.0f - kButtonCount * step;
  const float btn_y = (static_cast<float>(height_) - 28.0f) * 0.5f;
  if (client_y < btn_y - 2 || client_y > btn_y + 30) return -1;
  for (int i = 0; i < kButtonCount; ++i) {
    float bx = start_x + i * step;
    if (client_x >= bx && client_x <= bx + 26.0f) return i;
  }
  return -1;
}

void DesktopLyricWindow::Render() {
  if (!hwnd_ || width_ <= 0 || height_ <= 0) return;

  HDC screen_dc = GetDC(nullptr);
  HDC mem_dc = CreateCompatibleDC(screen_dc);
  BITMAPINFO bmi{};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = width_;
  bmi.bmiHeader.biHeight = -height_;
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  HBITMAP dib = CreateDIBSection(screen_dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
  HGDIOBJ old_bmp = SelectObject(mem_dc, dib);

  {
    Gdiplus::Graphics g(mem_dc);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
    // 极微 alpha 底色保证整个透明条区域可接收鼠标悬停与拖拽事件，肉眼完全透明
    g.Clear(Gdiplus::Color(1, 0, 0, 0));

    const float badge_size = std::clamp(static_cast<float>(height_ - 12), 20.0f, 24.0f);
    const float badge_x = static_cast<float>(width_) - badge_size - 8.0f;
    const float badge_y = (static_cast<float>(height_) - badge_size) * 0.5f;
    DrawBrandBadge(g, badge_x, badge_y, badge_size, light_theme_);

    if (hovering_bar_) {
      const Gdiplus::Color icon_fg = light_theme_
          ? Gdiplus::Color(225, 32, 36, 44)
          : Gdiplus::Color(232, 232, 238, 248);
      const float step = 30.0f;
      const float start_x = badge_x - 8.0f - kButtonCount * step;
      const float btn_y = (static_cast<float>(height_) - 26.0f) * 0.5f;
      for (int i = 0; i < kButtonCount; ++i) {
        float bx = start_x + i * step;
        if (pressed_btn_ == i || hovered_btn_ == i) {
          BYTE hi = pressed_btn_ == i ? 54 : 28;
          Gdiplus::SolidBrush hi_b(light_theme_
              ? Gdiplus::Color(hi, 15, 23, 42)
              : Gdiplus::Color(hi, 255, 255, 255));
          g.FillEllipse(&hi_b, bx, btn_y, 26.0f, 26.0f);
        }
        DrawMinimalIcon(g, i, is_playing_, is_favorite_, bx, btn_y, 26.0f, icon_fg);
      }
    } else {
      const float max_w = std::max(40.0f, badge_x - 14.0f);
      const float text_px = std::clamp(static_cast<float>(font_size_ * 0.80), 15.0f,
                                       std::max(16.0f, static_cast<float>(height_) * 0.62f));
      Gdiplus::FontFamily fam(L"Microsoft YaHei UI");
      Gdiplus::Font font(&fam, text_px, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
      Gdiplus::StringFormat fmt;
      fmt.SetAlignment(Gdiplus::StringAlignmentFar);
      fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
      fmt.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
      fmt.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);

      const wchar_t* line = primary_.empty() ? L"墨海歌词" : primary_.c_str();
      Gdiplus::RectF layout(4.0f, 0.0f, max_w, static_cast<float>(height_));
      Gdiplus::RectF bounds{};
      g.MeasureString(line, -1, &font, layout, &fmt, &bounds);

      BYTE dim_a = static_cast<BYTE>(std::lround(opacity_ * 205.0));
      Gdiplus::SolidBrush base_brush(light_theme_
          ? Gdiplus::Color(dim_a, 72, 76, 86)
          : Gdiplus::Color(dim_a, 214, 222, 235));
      g.DrawString(line, -1, &font, layout, &fmt, &base_brush);

      if (line_progress_ > 0.005) {
        Gdiplus::GraphicsState saved = g.Save();
        float clip_w = bounds.Width * static_cast<float>(line_progress_);
        g.SetClip(Gdiplus::RectF(bounds.X, 0.0f, clip_w, static_cast<float>(height_)));
        BYTE r = static_cast<BYTE>((accent_argb_ >> 16) & 0xFF);
        BYTE gr = static_cast<BYTE>((accent_argb_ >> 8) & 0xFF);
        BYTE b = static_cast<BYTE>(accent_argb_ & 0xFF);
        Gdiplus::SolidBrush hi_brush(Gdiplus::Color(255, r, gr, b));
        g.DrawString(line, -1, &font, layout, &fmt, &hi_brush);
        g.Restore(saved);
      }
    }
  }

  POINT src{0, 0};
  POINT dst{pos_x_, pos_y_};
  SIZE sz{width_, height_};
  BLENDFUNCTION bf{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
  UpdateLayeredWindow(hwnd_, screen_dc, &dst, &sz, mem_dc, &src, 0, &bf, ULW_ALPHA);

  SelectObject(mem_dc, old_bmp);
  DeleteObject(dib);
  DeleteDC(mem_dc);
  ReleaseDC(nullptr, screen_dc);
}

void DesktopLyricWindow::InvokeAction(const char* action) {
  if (!channel_ || !action) return;
  flutter::EncodableMap payload;
  payload[flutter::EncodableValue("action")] = flutter::EncodableValue(action);
  channel_->InvokeMethod("onAction", std::make_unique<flutter::EncodableValue>(payload));
}

void DesktopLyricWindow::ShowContextMenu(int screen_x, int screen_y) {
  HMENU menu = CreatePopupMenu();
  AppendMenuW(menu, MF_STRING, kMenuTogglePlay, is_playing_ ? L"暂停" : L"播放");
  AppendMenuW(menu, MF_STRING, kMenuPrev, L"上一首");
  AppendMenuW(menu, MF_STRING, kMenuNext, L"下一首");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kMenuToggleLock, locked_ ? L"解锁任务栏位置" : L"固定任务栏位置");
  AppendMenuW(menu, MF_STRING, kMenuResetPos, L"重置默认任务栏位置");
  AppendMenuW(menu, MF_STRING, kMenuClose, L"关闭任务栏歌词");
  SetForegroundWindow(hwnd_);
  UINT cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, screen_x, screen_y, 0, hwnd_, nullptr);
  DestroyMenu(menu);
  if (cmd == kMenuTogglePlay) InvokeAction("togglePlay");
  else if (cmd == kMenuPrev) InvokeAction("prev");
  else if (cmd == kMenuNext) InvokeAction("next");
  else if (cmd == kMenuToggleLock) InvokeAction(locked_ ? "unlock" : "lock");
  else if (cmd == kMenuResetPos) {
    pos_x_ = -1;
    pos_y_ = -1;
    InvokeAction("resetPosition");
    SyncTaskbarPlacement(true);
  } else if (cmd == kMenuClose) {
    InvokeAction("close");
  }
}

LRESULT CALLBACK DesktopLyricWindow::WndProc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam) {
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lparam);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
  }
  auto* self = reinterpret_cast<DesktopLyricWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  return self ? self->HandleMessage(hwnd, msg, wparam, lparam) : DefWindowProcW(hwnd, msg, wparam, lparam);
}

LRESULT DesktopLyricWindow::HandleMessage(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam) {
  switch (msg) {
    case WM_TIMER:
      if (wparam == kTimerDockSync && !dragging_) SyncTaskbarPlacement(false);
      return 0;
    case WM_DISPLAYCHANGE:
    case WM_SETTINGCHANGE:
      SyncTaskbarPlacement(true);
      return 0;
    case WM_SETCURSOR: {
      POINT pt{};
      GetCursorPos(&pt);
      ScreenToClient(hwnd, &pt);
      int hit = HitTestButton(pt.x, pt.y);
      SetCursor(LoadCursor(nullptr, hit >= 0 ? IDC_HAND : (locked_ ? IDC_ARROW : IDC_SIZEALL)));
      return TRUE;
    }
    case WM_LBUTTONDOWN: {
      POINT pt{static_cast<short>(LOWORD(lparam)), static_cast<short>(HIWORD(lparam))};
      int hit = HitTestButton(pt.x, pt.y);
      if (hit >= 0) {
        pressed_btn_ = hit;
        SetCapture(hwnd);
        Render();
        return 0;
      }
      if (!locked_) {
        dragging_ = true;
        GetCursorPos(&drag_cursor_start_);
        GetWindowRect(hwnd, &drag_rect_start_);
        SetCapture(hwnd);
        return 0;
      }
      break;
    }
    case WM_MOUSEMOVE: {
      bool need_render = false;
      if (!tracking_mouse_) {
        TRACKMOUSEEVENT tme{sizeof(tme), TME_LEAVE, hwnd, 0};
        tracking_mouse_ = TrackMouseEvent(&tme) != FALSE;
      }
      if (!hovering_bar_) {
        hovering_bar_ = true;
        need_render = true;
      }
      if (dragging_) {
        POINT pt{};
        GetCursorPos(&pt);
        HWND taskbar = FindWindowW(L"Shell_TrayWnd", nullptr);
        RECT tb{};
        int nx = drag_rect_start_.left + (pt.x - drag_cursor_start_.x);
        if (taskbar && GetWindowRect(taskbar, &tb)) {
          nx = std::clamp(nx, static_cast<int>(tb.left) + 6,
                          std::max(static_cast<int>(tb.left) + 6, static_cast<int>(tb.right) - width_ - 6));
        }
        pos_x_ = nx;
        SetWindowPos(hwnd, HWND_TOPMOST, pos_x_, pos_y_, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE);
        return 0;
      }
      int hit = HitTestButton(static_cast<short>(LOWORD(lparam)), static_cast<short>(HIWORD(lparam)));
      if (hit != hovered_btn_) {
        hovered_btn_ = hit;
        need_render = true;
      }
      if (need_render) Render();
      break;
    }
    case WM_MOUSELEAVE:
      tracking_mouse_ = false;
      if (hovering_bar_ || hovered_btn_ != -1 || pressed_btn_ != -1) {
        hovering_bar_ = false;
        hovered_btn_ = -1;
        pressed_btn_ = -1;
        Render();
      }
      return 0;
    case WM_LBUTTONUP: {
      if (pressed_btn_ >= 0) {
        int btn = pressed_btn_;
        pressed_btn_ = -1;
        ReleaseCapture();
        int hit = HitTestButton(static_cast<short>(LOWORD(lparam)), static_cast<short>(HIWORD(lparam)));
        Render();
        if (hit == btn) {
          if (btn == 0) InvokeAction("prev");
          else if (btn == 1) InvokeAction("togglePlay");
          else if (btn == 2) InvokeAction("next");
          else if (btn == 3) InvokeAction("toggleFavorite");
        }
        return 0;
      }
      if (dragging_) {
        dragging_ = false;
        ReleaseCapture();
        if (channel_) {
          flutter::EncodableMap bounds;
          bounds[flutter::EncodableValue("x")] = flutter::EncodableValue(pos_x_);
          bounds[flutter::EncodableValue("y")] = flutter::EncodableValue(pos_y_);
          channel_->InvokeMethod("onBoundsChanged", std::make_unique<flutter::EncodableValue>(bounds));
        }
        return 0;
      }
      break;
    }
    case WM_RBUTTONUP: {
      POINT pt{};
      GetCursorPos(&pt);
      ShowContextMenu(pt.x, pt.y);
      return 0;
    }
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
  }
  return DefWindowProcW(hwnd, msg, wparam, lparam);
}
