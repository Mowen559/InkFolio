#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>

#include "desktop_drop_clipboard_bridge.h"
#include "desktop_lyric_window.h"
#include "os_controls_channel.h"
#include "win32_window.h"
#include "windows_smtc_bridge.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Native fullscreen state & channel for PlayerPage.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> window_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> os_controls_channel_;
  std::unique_ptr<DesktopLyricWindow> desktop_lyric_window_;
  std::unique_ptr<DesktopDropClipboardBridge> drop_clipboard_bridge_;
  std::unique_ptr<WindowsSmtcBridge> smtc_bridge_;
  bool is_fullscreen_ = false;
  LONG saved_style_ = 0;
  RECT saved_rect_{};
  double aspect_ratio_ = 0.0;
  int min_width_logical_ = 320;
  int min_height_logical_ = 420;
  bool boss_hotkey_registered_ = false;
  void SetFullscreen(bool fullscreen);
  void ApplyAspectRatioToSizingRect(WPARAM edge, RECT* rect, HWND hwnd) const;
  void RegisterDefaultBossHotKey(HWND hwnd, bool* out_ok, std::string* out_label);
  void UnregisterBossHotKey(HWND hwnd);
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
