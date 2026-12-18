#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <atomic>
#include <memory>

#include "win32_window.h"
#include "windows_tray.h"

// A window that hosts a Flutter view plus Windows-native desktop channels
// (firewall elevation and system tray).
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
  void RegisterWindowsChannel();
  void HandleWindowsCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleAllowFirewall(
      const flutter::EncodableMap* args,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleTrayInit(
      const flutter::EncodableMap* args,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleTrayUpdate(
      const flutter::EncodableMap* args,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Native `dsh/windows` channel (firewall elevation and system tray).
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      windows_channel_;
  WindowsTray tray_;
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
      pending_firewall_result_;
  std::shared_ptr<std::atomic<bool>> alive_ =
      std::make_shared<std::atomic<bool>>(false);

  // Whether the window has been shown yet (see the fallback in OnCreate).
  bool shown_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
