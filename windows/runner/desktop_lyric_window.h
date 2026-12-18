#ifndef RUNNER_DESKTOP_LYRIC_WINDOW_H_
#define RUNNER_DESKTOP_LYRIC_WINDOW_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <memory>
#include <string>

// Windows 原生半透明置顶独立桌面歌词悬浮窗（GDI+ 抗锯齿渲染 + 鼠标穿透锁定 + 拖拽持久化坐标）
class DesktopLyricWindow {
 public:
  DesktopLyricWindow();
  ~DesktopLyricWindow();

  void Attach(flutter::BinaryMessenger* messenger);
  void Detach();

 private:
  void EnsureCreated();
  void ApplyState(const flutter::EncodableMap& args);
  void HideWindow();
  void Render();
  void UpdateClickThroughStyle();
  void ShowContextMenu(int screen_x, int screen_y);

  static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam);
  LRESULT HandleMessage(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam);

  HWND hwnd_ = nullptr;
  ULONG_PTR gdiplus_token_ = 0;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  std::wstring primary_ = L"";
  std::wstring secondary_ = L"";
  bool visible_ = false;
  bool locked_ = false;
  bool is_playing_ = false;
  bool dragging_ = false;
  POINT drag_cursor_start_{};
  RECT drag_rect_start_{};
  double opacity_ = 0.84;
  double font_size_ = 22.0;
  int pos_x_ = -1;
  int pos_y_ = -1;
};

#endif  // RUNNER_DESKTOP_LYRIC_WINDOW_H_
