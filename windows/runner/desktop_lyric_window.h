#ifndef RUNNER_DESKTOP_LYRIC_WINDOW_H_
#define RUNNER_DESKTOP_LYRIC_WINDOW_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <memory>
#include <string>

// Windows 原生任务栏透明歌词条：
// - 常态：零底框透明融合任务栏 + 双层裁剪卡拉 OK 进度高亮歌词 + 右侧品牌徽章；
// - 悬停：自动切换为极简线性图标播控条（上一首 / 播放暂停 / 下一首 / 收藏 / 徽章），按住可拖动定位。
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
  bool is_favorite_ = false;
  bool hovering_bar_ = false;
  bool dragging_ = false;
  bool tracking_mouse_ = false;
  bool light_theme_ = false;
  int hovered_btn_ = -1;
  int pressed_btn_ = -1;
  POINT drag_cursor_start_{};
  RECT drag_rect_start_{};
  double line_progress_ = 0.0;
  int accent_argb_ = 0xFF1677FF;
  double opacity_ = 0.92;
  double font_size_ = 22.0;
  int width_ = 360;
  int height_ = 38;
  int pos_x_ = -1;
  int pos_y_ = -1;
};

#endif  // RUNNER_DESKTOP_LYRIC_WINDOW_H_
