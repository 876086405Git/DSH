#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <atomic>
#include <memory>
#include <string>

#include "render_config.h"
#include "win32_window.h"
#include "windows_drop.h"
#include "windows_tray.h"

// A window that hosts a Flutter view plus Windows-native desktop channels
// (firewall elevation, system tray, and ANGLE render-mode controls).
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  FlutterWindow(const flutter::DartProject& project,
                render_config::Resolution render_resolution,
                std::wstring render_config_path,
                std::wstring render_diag_path,
                bool start_minimized = false);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void CleanupBeforeEngineTeardown();
  void RegisterWindowsChannel();
  void RegisterDropTarget();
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
  void HandleGetRenderMode(
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleSetRenderMode(
      const flutter::EncodableMap* args,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleReadClipboardAttachment(
      const flutter::EncodableMap* args,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleSetDropEnabled(
      const flutter::EncodableValue* args,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleSetAutoStart(
      const flutter::EncodableMap* args,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleGetDesktopInstallInfo(
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleLaunchDesktopInstaller(
      const flutter::EncodableMap* args,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleRevealInExplorer(
      const flutter::EncodableMap* args,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  // The project to run.
  flutter::DartProject project_;
  render_config::Resolution render_resolution_;
  std::wstring render_config_path_;
  std::wstring render_diag_path_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Native `dsh/windows` channel (firewall, tray, render mode, clipboard, drop).
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      windows_channel_;
  WindowsTray tray_;
  WindowsDropTarget* drop_target_ = nullptr;
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
      pending_firewall_result_;
  std::shared_ptr<std::atomic<bool>> alive_ =
      std::make_shared<std::atomic<bool>>(false);

  // Whether the window has been shown yet (see the fallback in OnCreate).
  bool shown_ = false;
  bool start_minimized_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
