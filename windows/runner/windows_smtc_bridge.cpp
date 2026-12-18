#include "windows_smtc_bridge.h"

#include <roapi.h>
#include <systemmediatransportcontrolsinterop.h>
#include <wrl/event.h>
#include <wrl/wrappers/corewrappers.h>

namespace {
using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Wrappers::HStringReference;
namespace WinMedia = ABI::Windows::Media;
using ButtonPressedHandler = ABI::Windows::Foundation::ITypedEventHandler<
    WinMedia::SystemMediaTransportControls*,
    WinMedia::SystemMediaTransportControlsButtonPressedEventArgs*>;

std::wstring ToWide(const std::string& utf8) {
  if (utf8.empty()) return L"";
  int len = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, nullptr, 0);
  if (len <= 1) return L"";
  std::wstring out(static_cast<size_t>(len - 1), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, &out[0], len);
  return out;
}

std::string ReadStr(const flutter::EncodableMap& args, const char* key) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return "";
  if (const auto* s = std::get_if<std::string>(&it->second)) return *s;
  return "";
}

bool ReadBool(const flutter::EncodableMap& args, const char* key, bool fallback) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return fallback;
  if (const auto* b = std::get_if<bool>(&it->second)) return *b;
  return fallback;
}
}  // namespace

WindowsSmtcBridge::WindowsSmtcBridge() = default;

WindowsSmtcBridge::~WindowsSmtcBridge() {
  Detach();
}

void WindowsSmtcBridge::Attach(HWND hwnd, flutter::BinaryMessenger* messenger) {
  hwnd_ = hwnd;
  HRESULT hr = RoInitialize(RO_INIT_SINGLETHREADED);
  if (SUCCEEDED(hr)) {
    ro_initialized_ = true;
  }
  agent_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "deepcloud/agent", &flutter::StandardMethodCodec::GetInstance());
  agent_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "updateMediaSession") {
          if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
            UpdateSession(*args);
          }
          result->Success(flutter::EncodableValue(true));
        } else if (call.method_name() == "consumePendingDeepLink" ||
                   call.method_name() == "consumePendingOpenFile") {
          result->Success(flutter::EncodableValue());
        } else if (call.method_name() == "syncDynamicShortcuts") {
          result->Success(flutter::EncodableValue(true));
        } else {
          result->NotImplemented();
        }
      });
  EnsureSmtcInitialized();
}

void WindowsSmtcBridge::Detach() {
  if (smtc_ && button_token_.value != 0) {
    smtc_->remove_ButtonPressed(button_token_);
    button_token_.value = 0;
  }
  smtc_.Reset();
  agent_channel_.reset();
  hwnd_ = nullptr;
  if (ro_initialized_) {
    RoUninitialize();
    ro_initialized_ = false;
  }
}

void WindowsSmtcBridge::EnsureSmtcInitialized() {
  if (smtc_ || !hwnd_) return;
  ComPtr<ISystemMediaTransportControlsInterop> interop;
  HStringReference class_id(RuntimeClass_Windows_Media_SystemMediaTransportControls);
  HRESULT hr = ABI::Windows::Foundation::GetActivationFactory(class_id.Get(), &interop);
  if (FAILED(hr) || !interop) return;

  hr = interop->GetForWindow(hwnd_, IID_PPV_ARGS(&smtc_));
  if (FAILED(hr) || !smtc_) return;

  smtc_->put_IsEnabled(TRUE);
  smtc_->put_IsPlayEnabled(TRUE);
  smtc_->put_IsPauseEnabled(TRUE);
  smtc_->put_IsNextEnabled(TRUE);
  smtc_->put_IsPreviousEnabled(TRUE);

  HWND target_hwnd = hwnd_;
  auto handler = Callback<ButtonPressedHandler>(
      [target_hwnd](WinMedia::ISystemMediaTransportControls*,
                    WinMedia::ISystemMediaTransportControlsButtonPressedEventArgs* args) -> HRESULT {
        if (!args || !target_hwnd) return S_OK;
        WinMedia::SystemMediaTransportControlsButton btn{};
        if (SUCCEEDED(args->get_Button(&btn))) {
          PostMessageW(target_hwnd, kWmSmtcCommand, static_cast<WPARAM>(btn), 0);
        }
        return S_OK;
      });
  if (handler) {
    smtc_->add_ButtonPressed(handler.Get(), &button_token_);
  }
}

void WindowsSmtcBridge::UpdateSession(const flutter::EncodableMap& args) {
  EnsureSmtcInitialized();
  if (!smtc_) return;

  const std::wstring title = ToWide(ReadStr(args, "title"));
  const std::wstring subtitle = ToWide(ReadStr(args, "subtitle"));
  const bool playing = ReadBool(args, "isPlaying", false);

  smtc_->put_PlaybackStatus(playing ? WinMedia::MediaPlaybackStatus_Playing
                                    : WinMedia::MediaPlaybackStatus_Paused);

  ComPtr<WinMedia::ISystemMediaTransportControlsDisplayUpdater> updater;
  if (SUCCEEDED(smtc_->get_DisplayUpdater(&updater)) && updater) {
    updater->put_Type(WinMedia::MediaPlaybackType_Music);
    ComPtr<WinMedia::IMusicDisplayProperties> music;
    if (SUCCEEDED(updater->get_MusicProperties(&music)) && music) {
      HStringReference title_ref(title.c_str(), static_cast<unsigned int>(title.size()));
      HStringReference artist_ref(subtitle.c_str(), static_cast<unsigned int>(subtitle.size()));
      music->put_Title(title_ref.Get());
      music->put_Artist(artist_ref.Get());
    }
    updater->Update();
  }
}

bool WindowsSmtcBridge::HandleWindowMessage(UINT message, WPARAM wparam, LPARAM) {
  if (message != kWmSmtcCommand) return false;
  DispatchCommandToDart(static_cast<int>(wparam));
  return true;
}

void WindowsSmtcBridge::DispatchCommandToDart(int button_id) {
  if (!agent_channel_) return;
  const char* cmd = nullptr;
  switch (button_id) {
    case WinMedia::SystemMediaTransportControlsButton_Play:
      cmd = "play";
      break;
    case WinMedia::SystemMediaTransportControlsButton_Pause:
      cmd = "pause";
      break;
    case WinMedia::SystemMediaTransportControlsButton_Next:
      cmd = "next";
      break;
    case WinMedia::SystemMediaTransportControlsButton_Previous:
      cmd = "prev";
      break;
    default:
      break;
  }
  if (!cmd) return;
  flutter::EncodableMap payload;
  payload[flutter::EncodableValue("command")] = flutter::EncodableValue(cmd);
  agent_channel_->InvokeMethod("onMediaCommand", std::make_unique<flutter::EncodableValue>(payload));
}
