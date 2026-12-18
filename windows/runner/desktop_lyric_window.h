#ifndef RUNNER_DESKTOP_LYRIC_WINDOW_H_
#define RUNNER_DESKTOP_LYRIC_WINDOW_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <memory>
#include <string>

// Windows 原生任务栏歌词条（锚定 Shell_TrayWnd 系统任务栏 + 内置上一首/播放暂停/下一首矢量按钮 + 适配明暗任务栏主题）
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
  void SyncTaskbarPlacement(bool force_render);
  void Render();
  void UpdateClickThroughStyle();
  void InvokeAction(const char* action);
  void ShowContextMenu(int screen_x, int screen_y);
  int HitTestButton(int client_x, int client_y) const;
  bool ResolveTaskbarPlacement(int* out_x, int* out_y, int* out_w, int* out_h, bool* out_occluded) const;

  static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam);
  LRESULT HandleMessage(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam);

  HWND hwnd_ = nullptr;
  ULONG_PTR gdiplus_token_ = 0;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  std::wstring primary_ = L"";
  std::wstring secondary_ = L"";
  bool visible_ = false;
  bool occluded_ = false;
  bool taskbar_mode_ = true;
  bool locked_ = false;
  bool is_playing_ = false;
  bool dragging_ = false;
  bool tracking_mouse_ = false;
  bool light_theme_ = false;
  int hovered_btn_ = -1;
  int pressed_btn_ = -1;
  POINT drag_cursor_start_{};
  RECT drag_rect_start_{};
  double opacity_ = 0.84;
  double font_size_ = 22.0;
  int width_ = 380;
  int height_ = 38;
  int pos_x_ = -1;
  int pos_y_ = -1;
};

#endif  // RUNNER_DESKTOP_LYRIC_WINDOW_H_
