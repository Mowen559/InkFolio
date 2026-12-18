#include "desktop_lyric_window.h"

#include <gdiplus.h>
#include <algorithm>
#include <cmath>

namespace {
constexpr wchar_t kLyricClassName[] = L"DEEPCLOUD_DESKTOP_LYRIC_WND";
constexpr UINT kMenuToggleLock = 1001;
constexpr UINT kMenuTogglePlay = 1002;
constexpr UINT kMenuPrev = 1003;
constexpr UINT kMenuNext = 1004;
constexpr UINT kMenuClose = 1005;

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
  wc.hCursor = LoadCursor(nullptr, IDC_SIZEALL);
  wc.lpszClassName = kLyricClassName;
  RegisterClassExW(&wc);

  RECT work{};
  SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  int w = 680;
  int h = 104;
  int default_x = (pos_x_ >= 0) ? pos_x_ : (work.left + ((work.right - work.left - w) / 2));
  int default_y = (pos_y_ >= 0) ? pos_y_ : (work.bottom - h - 42);
  pos_x_ = default_x;
  pos_y_ = default_y;

  DWORD ex = WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE;
  if (locked_) ex |= WS_EX_TRANSPARENT;
  hwnd_ = CreateWindowExW(ex, kLyricClassName, L"DeepCloud Desktop Lyric",
                          WS_POPUP, default_x, default_y, w, h, nullptr, nullptr,
                          wc.hInstance, this);
}

void DesktopLyricWindow::ApplyState(const flutter::EncodableMap& args) {
  primary_ = ReadMapString(args, "primary");
  secondary_ = ReadMapString(args, "secondary");
  is_playing_ = ReadMapBool(args, "isPlaying", false);
  locked_ = ReadMapBool(args, "locked", false);
  opacity_ = std::clamp(ReadMapDouble(args, "opacity", 0.84), 0.35, 1.0);
  font_size_ = std::clamp(ReadMapDouble(args, "fontSize", 22.0), 16.0, 36.0);
  visible_ = ReadMapBool(args, "visible", false);
  int req_x = ReadMapInt(args, "x", -1);
  int req_y = ReadMapInt(args, "y", -1);
  if (req_x >= 0 && req_y >= 0) {
    pos_x_ = req_x;
    pos_y_ = req_y;
  }
  if (!visible_) {
    HideWindow();
    return;
  }
  EnsureCreated();
  UpdateClickThroughStyle();
  if (hwnd_) {
    SetWindowPos(hwnd_, HWND_TOPMOST, pos_x_, pos_y_, 0, 0,
                 SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
    Render();
  }
}

void DesktopLyricWindow::HideWindow() {
  visible_ = false;
  if (hwnd_) ShowWindow(hwnd_, SW_HIDE);
}

void DesktopLyricWindow::UpdateClickThroughStyle() {
  if (!hwnd_) return;
  LONG_PTR ex = GetWindowLongPtrW(hwnd_, GWL_EXSTYLE);
  if (locked_) ex |= WS_EX_TRANSPARENT;
  else ex &= ~static_cast<LONG_PTR>(WS_EX_TRANSPARENT);
  SetWindowLongPtrW(hwnd_, GWL_EXSTYLE, ex);
}

void DesktopLyricWindow::Render() {
  if (!hwnd_) return;
  const int width = 680;
  const int height = static_cast<int>(std::lround(font_size_ * 3.1 + 38.0));

  HDC screen_dc = GetDC(nullptr);
  HDC mem_dc = CreateCompatibleDC(screen_dc);
  BITMAPINFO bmi{};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = width;
  bmi.bmiHeader.biHeight = -height;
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
    g.Clear(Gdiplus::Color(0, 0, 0, 0));

    BYTE bg_alpha = static_cast<BYTE>(std::lround(opacity_ * 175.0));
    Gdiplus::GraphicsPath path;
    const float r = 22.0f;
    const float wf = static_cast<float>(width - 4);
    const float hf = static_cast<float>(height - 4);
    path.AddArc(2.0f, 2.0f, r * 2, r * 2, 180, 90);
    path.AddArc(wf - r * 2, 2.0f, r * 2, r * 2, 270, 90);
    path.AddArc(wf - r * 2, hf - r * 2, r * 2, r * 2, 0, 90);
    path.AddArc(2.0f, hf - r * 2, r * 2, r * 2, 90, 90);
    path.CloseFigure();

    Gdiplus::SolidBrush bg_brush(Gdiplus::Color(bg_alpha, 20, 24, 34));
    g.FillPath(&bg_brush, &path);
    Gdiplus::Pen border_pen(Gdiplus::Color(70, 255, 255, 255), 1.0f);
    g.DrawPath(&border_pen, &path);

    Gdiplus::FontFamily family(L"Microsoft YaHei UI");
    Gdiplus::Font primary_font(&family, static_cast<Gdiplus::REAL>(font_size_), Gdiplus::FontStyleBold, Gdiplus::UnitPixel);
    Gdiplus::Font sec_font(&family, static_cast<Gdiplus::REAL>(std::max(12.0, font_size_ * 0.62)), Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
    Gdiplus::StringFormat fmt;
    fmt.SetAlignment(Gdiplus::StringAlignmentCenter);
    fmt.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
    fmt.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);

    Gdiplus::RectF primary_rect(18.0f, 12.0f, wf - 32.0f, static_cast<float>(font_size_ * 1.45));
    Gdiplus::RectF shadow_rect(19.0f, 13.5f, wf - 32.0f, static_cast<float>(font_size_ * 1.45));
    Gdiplus::SolidBrush shadow_brush(Gdiplus::Color(150, 0, 0, 0));
    Gdiplus::SolidBrush primary_brush(Gdiplus::Color(255, 255, 255, 255));
    const wchar_t* line1 = primary_.empty() ? L"DeepCloud 桌面歌词" : primary_.c_str();
    g.DrawString(line1, -1, &primary_font, shadow_rect, &fmt, &shadow_brush);
    g.DrawString(line1, -1, &primary_font, primary_rect, &fmt, &primary_brush);

    if (!secondary_.empty()) {
      Gdiplus::RectF sec_rect(18.0f, static_cast<float>(16.0 + font_size_ * 1.42), wf - 32.0f, 28.0f);
      Gdiplus::SolidBrush sec_brush(Gdiplus::Color(200, 210, 222, 240));
      g.DrawString(secondary_.c_str(), -1, &sec_font, sec_rect, &fmt, &sec_brush);
    }
  }

  POINT src{0, 0};
  POINT dst{pos_x_, pos_y_};
  SIZE sz{width, height};
  BLENDFUNCTION bf{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
  UpdateLayeredWindow(hwnd_, screen_dc, &dst, &sz, mem_dc, &src, 0, &bf, ULW_ALPHA);

  SelectObject(mem_dc, old_bmp);
  DeleteObject(dib);
  DeleteDC(mem_dc);
  ReleaseDC(nullptr, screen_dc);
}

void DesktopLyricWindow::ShowContextMenu(int screen_x, int screen_y) {
  HMENU menu = CreatePopupMenu();
  AppendMenuW(menu, MF_STRING, kMenuTogglePlay, is_playing_ ? L"暂停" : L"播放");
  AppendMenuW(menu, MF_STRING, kMenuPrev, L"上一曲");
  AppendMenuW(menu, MF_STRING, kMenuNext, L"下一曲");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kMenuToggleLock, locked_ ? L"解锁歌词位置" : L"锁定歌词（鼠标穿透）");
  AppendMenuW(menu, MF_STRING, kMenuClose, L"关闭桌面歌词");
  SetForegroundWindow(hwnd_);
  UINT cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, screen_x, screen_y, 0, hwnd_, nullptr);
  DestroyMenu(menu);
  if (!channel_ || cmd == 0) return;
  const char* act = nullptr;
  if (cmd == kMenuTogglePlay) act = "togglePlay";
  else if (cmd == kMenuPrev) act = "prev";
  else if (cmd == kMenuNext) act = "next";
  else if (cmd == kMenuToggleLock) act = locked_ ? "unlock" : "lock";
  else if (cmd == kMenuClose) act = "close";
  if (act) {
    flutter::EncodableMap payload;
    payload[flutter::EncodableValue("action")] = flutter::EncodableValue(act);
    channel_->InvokeMethod("onAction", std::make_unique<flutter::EncodableValue>(payload));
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
    case WM_LBUTTONDOWN:
      if (!locked_) {
        dragging_ = true;
        GetCursorPos(&drag_cursor_start_);
        GetWindowRect(hwnd, &drag_rect_start_);
        SetCapture(hwnd);
        return 0;
      }
      break;
    case WM_MOUSEMOVE:
      if (dragging_) {
        POINT pt{};
        GetCursorPos(&pt);
        pos_x_ = drag_rect_start_.left + (pt.x - drag_cursor_start_.x);
        pos_y_ = drag_rect_start_.top + (pt.y - drag_cursor_start_.y);
        SetWindowPos(hwnd, HWND_TOPMOST, pos_x_, pos_y_, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE);
        return 0;
      }
      break;
    case WM_LBUTTONUP:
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
