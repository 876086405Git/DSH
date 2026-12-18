#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "firewall_elevation.h"
#include "flutter/generated_plugin_registrant.h"
#include "utils.h"
#include "windows_clipboard.h"
#include "windows_installer.h"

namespace {

constexpr UINT_PTR kShowFallbackTimer = 1;
constexpr UINT kFirewallDoneMessage = WM_APP + 102;
constexpr char kWindowsChannelName[] = "dsh/windows";

const flutter::EncodableValue* FindValue(const flutter::EncodableMap* map,
                                         const char* key) {
  if (map == nullptr) {
    return nullptr;
  }
  auto it = map->find(flutter::EncodableValue(key));
  return it == map->end() ? nullptr : &it->second;
}

const std::string* FindString(const flutter::EncodableMap* map,
                              const char* key) {
  const auto* value = FindValue(map, key);
  return value ? std::get_if<std::string>(value) : nullptr;
}

bool ParseTrayItems(const flutter::EncodableValue* raw_items,
                    std::vector<WindowsTrayMenuItem>* out) {
  out->clear();
  if (raw_items == nullptr) {
    return true;
  }
  const auto* list = std::get_if<flutter::EncodableList>(raw_items);
  if (list == nullptr) {
    return false;
  }
  for (const auto& entry : *list) {
    const auto* map = std::get_if<flutter::EncodableMap>(&entry);
    if (map == nullptr) {
      return false;
    }
    WindowsTrayMenuItem item;
    if (const auto* sep = FindValue(map, "separator")) {
      if (const auto* b = std::get_if<bool>(sep)) {
        item.separator = *b;
      }
    }
    if (const auto* disabled = FindValue(map, "disabled")) {
      if (const auto* b = std::get_if<bool>(disabled)) {
        item.disabled = *b;
      }
    }
    if (!item.separator) {
      const auto* key = FindString(map, "key");
      const auto* label = FindString(map, "label");
      if (key == nullptr || label == nullptr) {
        return false;
      }
      item.key = *key;
      if (!Utf16FromUtf8(*label, &item.label)) {
        return false;
      }
    }
    out->push_back(std::move(item));
  }
  return true;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             render_config::Resolution render_resolution,
                             std::wstring render_config_path,
                             std::wstring render_diag_path,
                             bool start_minimized)
    : project_(project),
      render_resolution_(std::move(render_resolution)),
      render_config_path_(std::move(render_config_path)),
      render_diag_path_(std::move(render_diag_path)),
      start_minimized_(start_minimized) {}

FlutterWindow::~FlutterWindow() {
  // Detach COM drop target, tray, and method channel before destroying the engine
  // outside WndProc (and before Win32Window destroys the HWND and OleUninitialize runs).
  CleanupBeforeEngineTeardown();
  flutter_controller_.reset();
}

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
    render_config::AppendDiagEvent(render_diag_path_, "on_create=failed_controller");
    return false;
  }
  render_config::AppendDiagEvent(render_diag_path_, "on_create=ok");
  alive_->store(true, std::memory_order_release);
  RegisterPlugins(flutter_controller_->engine());
  RegisterWindowsChannel();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  RegisterDropTarget();

  // Dart shows the window once it has put it where it was last (lib/desktop/window.dart);
  // showing it here would flash it at the default place first. If Dart never does, the
  // timer below does, so a start-up failure leaves a window with the error, not nothing.
  auto alive = alive_;
  HWND hwnd = GetHandle();
  std::wstring diag_path = render_diag_path_;
  flutter_controller_->engine()->SetNextFrameCallback(
      [alive, hwnd, diag_path = std::move(diag_path), this]() {
        render_config::AppendDiagEvent(diag_path, "first_frame=ok");
        if (alive->load(std::memory_order_acquire) && !shown_ &&
            !start_minimized_ && hwnd != nullptr) {
          ::SetTimer(hwnd, kShowFallbackTimer, 6000, nullptr);
        }
      });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::CleanupBeforeEngineTeardown() {
  alive_->store(false, std::memory_order_release);
  HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    ::KillTimer(hwnd, kShowFallbackTimer);
    MSG msg{};
    while (::PeekMessageW(&msg, hwnd, kFirewallDoneMessage,
                          kFirewallDoneMessage, PM_REMOVE)) {
      delete reinterpret_cast<firewall::ElevationResult*>(msg.lParam);
    }
  }
  if (drop_target_ != nullptr) {
    drop_target_->Detach();
    drop_target_->Release();
    drop_target_ = nullptr;
  }
  tray_.Destroy();
  pending_firewall_result_.reset();
  if (windows_channel_) {
    windows_channel_->SetMethodCallHandler(nullptr);
    windows_channel_.reset();
  }
}

void FlutterWindow::OnDestroy() {
  // Defer flutter_controller_.reset() to ~FlutterWindow() so WM_DESTROY never
  // tears down the Flutter engine re-entrantly inside WndProc.
  CleanupBeforeEngineTeardown();
  Win32Window::OnDestroy();
}

void FlutterWindow::RegisterWindowsChannel() {
  windows_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), kWindowsChannelName,
          &flutter::StandardMethodCodec::GetInstance());
  windows_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HandleWindowsCall(call, std::move(result));
      });
}

void FlutterWindow::RegisterDropTarget() {
  if (!flutter_controller_ || !flutter_controller_->view()) {
    return;
  }
  HWND child_hwnd = flutter_controller_->view()->GetNativeWindow();
  if (child_hwnd == nullptr) {
    return;
  }
  auto alive = alive_;
  auto* target = new WindowsDropTarget(
      [this, alive](bool active, int count) {
        if (!alive->load(std::memory_order_acquire) || !windows_channel_) {
          return;
        }
        flutter::EncodableMap map;
        map[flutter::EncodableValue("active")] = flutter::EncodableValue(active);
        map[flutter::EncodableValue("count")] = flutter::EncodableValue(count);
        windows_channel_->InvokeMethod(
            "onDropHover",
            std::make_unique<flutter::EncodableValue>(std::move(map)));
      },
      [this, alive](std::vector<std::string> paths) {
        if (!alive->load(std::memory_order_acquire) || !windows_channel_) {
          return;
        }
        flutter::EncodableList list;
        list.reserve(paths.size());
        for (auto& path : paths) {
          list.emplace_back(std::move(path));
        }
        windows_channel_->InvokeMethod(
            "onDropFiles",
            std::make_unique<flutter::EncodableValue>(std::move(list)));
      });
  if (!target->Attach(child_hwnd)) {
    target->Detach();
    target->Release();
    return;
  }
  drop_target_ = target;
}

void FlutterWindow::HandleWindowsCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* args =
      call.arguments()
          ? std::get_if<flutter::EncodableMap>(call.arguments())
          : nullptr;
  const std::string& method = call.method_name();
  if (method == "allowFirewall") {
    HandleAllowFirewall(args, std::move(result));
  } else if (method == "trayInit") {
    HandleTrayInit(args, std::move(result));
  } else if (method == "trayUpdate") {
    HandleTrayUpdate(args, std::move(result));
  } else if (method == "trayDestroy") {
    tray_.Destroy();
    result->Success(flutter::EncodableValue(true));
  } else if (method == "getRenderMode") {
    HandleGetRenderMode(std::move(result));
  } else if (method == "setRenderMode") {
    HandleSetRenderMode(args, std::move(result));
  } else if (method == "hasClipboardAttachment") {
    result->Success(
        flutter::EncodableValue(desktop_clipboard::HasClipboardAttachment()));
  } else if (method == "readClipboardAttachment") {
    HandleReadClipboardAttachment(args, std::move(result));
  } else if (method == "setDropEnabled") {
    HandleSetDropEnabled(call.arguments(), std::move(result));
  } else if (method == "getAutoStart") {
    result->Success(flutter::EncodableValue(windows_installer::GetAutoStart()));
  } else if (method == "setAutoStart") {
    HandleSetAutoStart(args, std::move(result));
  } else if (method == "getDesktopInstallInfo") {
    HandleGetDesktopInstallInfo(std::move(result));
  } else if (method == "launchDesktopInstaller") {
    HandleLaunchDesktopInstaller(args, std::move(result));
  } else if (method == "revealInExplorer") {
    HandleRevealInExplorer(args, std::move(result));
  } else {
    result->NotImplemented();
  }
}

void FlutterWindow::HandleAllowFirewall(
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (pending_firewall_result_) {
    result->Error("busy", "firewall elevation is already in progress");
    return;
  }

  std::wstring exe_path = GetExecutablePath();
  if (exe_path.empty()) {
    result->Error("failed", "could not resolve executable path");
    return;
  }

  std::wstring raw_program;
  if (const auto* arg_program = FindString(args, "program")) {
    if (!arg_program->empty()) {
      if (!Utf16FromUtf8(*arg_program, &raw_program)) {
        result->Error("invalid_program", "program path is not valid UTF-8");
        return;
      }
    }
  }
  if (raw_program.empty()) {
    raw_program = firewall::DefaultBundledNodePath(exe_path);
  }

  firewall::PathValidation checked =
      firewall::ValidateNodeProgramPath(raw_program);
  if (!checked.ok) {
    result->Error(checked.error_code, checked.error_message);
    return;
  }
  if (!firewall::IsRegularFile(checked.normalized)) {
    result->Error("not_found", "bundled node.exe was not found");
    return;
  }

  pending_firewall_result_ = std::move(result);
  HWND hwnd = GetHandle();
  auto alive = alive_;
  std::wstring normalized = std::move(checked.normalized);
  std::thread([alive, hwnd, exe = std::move(exe_path),
               program = std::move(normalized)]() {
    auto outcome = firewall::LaunchElevatedUpdate(hwnd, exe, program);
    if (!alive->load(std::memory_order_acquire) || hwnd == nullptr) {
      return;
    }
    auto* payload = new firewall::ElevationResult(std::move(outcome));
    if (!::PostMessageW(hwnd, kFirewallDoneMessage, 0,
                        reinterpret_cast<LPARAM>(payload))) {
      delete payload;
    }
  }).detach();
}

void FlutterWindow::HandleTrayInit(
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  std::wstring icon_path;
  if (const auto* icon_utf8 = FindString(args, "iconPath")) {
    if (!Utf16FromUtf8(*icon_utf8, &icon_path)) {
      result->Error("invalid_args", "iconPath is not valid UTF-8");
      return;
    }
  }
  std::wstring tooltip;
  if (const auto* tip_utf8 = FindString(args, "toolTip")) {
    if (!Utf16FromUtf8(*tip_utf8, &tooltip)) {
      result->Error("invalid_args", "toolTip is not valid UTF-8");
      return;
    }
  }
  std::vector<WindowsTrayMenuItem> items;
  if (!ParseTrayItems(FindValue(args, "items"), &items)) {
    result->Error("invalid_args", "invalid tray menu items");
    return;
  }

  auto alive = alive_;
  bool ok = tray_.Init(
      GetHandle(), icon_path, tooltip, items,
      [this, alive](const std::string& key) {
        if (!alive->load(std::memory_order_acquire) || !windows_channel_) {
          return;
        }
        windows_channel_->InvokeMethod(
            "onTrayAction",
            std::make_unique<flutter::EncodableValue>(key));
      });
  if (!ok) {
    result->Error("tray_unavailable", "could not initialize Windows tray icon");
    return;
  }
  result->Success(flutter::EncodableValue(true));
}

void FlutterWindow::HandleTrayUpdate(
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (!tray_.IsActive()) {
    result->Success(flutter::EncodableValue(false));
    return;
  }
  if (const auto* tip_utf8 = FindString(args, "toolTip")) {
    std::wstring tooltip;
    if (!Utf16FromUtf8(*tip_utf8, &tooltip)) {
      result->Error("invalid_args", "toolTip is not valid UTF-8");
      return;
    }
    tray_.SetToolTip(tooltip);
  }
  if (const auto* raw_items = FindValue(args, "items")) {
    std::vector<WindowsTrayMenuItem> items;
    if (!ParseTrayItems(raw_items, &items)) {
      result->Error("invalid_args", "invalid tray menu items");
      return;
    }
    tray_.SetMenu(items);
  }
  result->Success(flutter::EncodableValue(true));
}

void FlutterWindow::HandleGetRenderMode(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  flutter::EncodableMap map;
  map[flutter::EncodableValue("mode")] = flutter::EncodableValue(
      std::string(render_config::SavedModeName(render_resolution_.saved)));
  map[flutter::EncodableValue("effective")] = flutter::EncodableValue(
      std::string(render_config::EffectiveModeName(render_resolution_.effective)));
  map[flutter::EncodableValue("source")] = flutter::EncodableValue(
      std::string(render_config::SourceName(render_resolution_.source)));
  map[flutter::EncodableValue("anglePlatform")] = flutter::EncodableValue(
      Utf8FromUtf16(render_resolution_.angle_platform.c_str()));
  result->Success(flutter::EncodableValue(map));
}

void FlutterWindow::HandleSetRenderMode(
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* raw_mode = FindString(args, "mode");
  render_config::SavedMode next_mode = render_config::SavedMode::kAuto;
  if (raw_mode == nullptr ||
      !render_config::TryParseSavedModeStrict(*raw_mode, &next_mode)) {
    result->Error("invalid_args", "mode must be 'software' or 'auto'");
    return;
  }
  bool restart = false;
  if (const auto* raw_restart = FindValue(args, "restart")) {
    if (const auto* b = std::get_if<bool>(raw_restart)) {
      restart = *b;
    } else {
      result->Error("invalid_args", "restart must be a boolean");
      return;
    }
  }
  if (!render_config::WriteSavedMode(render_config_path_, next_mode)) {
    result->Error("write_failed", "could not persist render mode");
    return;
  }
  render_resolution_.saved = next_mode;
  render_config::AppendDiagEvent(
      render_diag_path_,
      std::string("set_render_mode=") + render_config::SavedModeName(next_mode));

  if (restart) {
    std::wstring exe_path = GetExecutablePath();
    if (!render_config::RelaunchSelf(exe_path, ::GetCurrentProcessId(),
                                     /*clear_angle_env=*/true,
                                     /*software_fallback_retry=*/false)) {
      result->Error("restart_failed", "could not launch restarted process");
      return;
    }
    render_config::AppendDiagEvent(render_diag_path_, "relaunch=started");
  }
  result->Success(flutter::EncodableValue(true));
}

void FlutterWindow::HandleReadClipboardAttachment(
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  constexpr size_t kDefaultMaxImageBytes = 20ULL * 1024ULL * 1024ULL;
  size_t max_image_bytes = kDefaultMaxImageBytes;
  if (const auto* raw_max = FindValue(args, "maxImageBytes")) {
    if (std::holds_alternative<int32_t>(*raw_max) ||
        std::holds_alternative<int64_t>(*raw_max)) {
      const int64_t value = raw_max->LongValue();
      if (value > 0) {
        max_image_bytes = static_cast<size_t>(value);
      }
    }
  }

  auto clip =
      desktop_clipboard::ReadClipboardAttachment(GetHandle(), max_image_bytes);
  flutter::EncodableMap map;
  switch (clip.kind) {
    case desktop_clipboard::AttachmentKind::kFiles: {
      map[flutter::EncodableValue("kind")] = flutter::EncodableValue("files");
      flutter::EncodableList list;
      list.reserve(clip.paths.size());
      for (auto& path : clip.paths) {
        list.emplace_back(std::move(path));
      }
      map[flutter::EncodableValue("paths")] =
          flutter::EncodableValue(std::move(list));
      break;
    }
    case desktop_clipboard::AttachmentKind::kImage: {
      map[flutter::EncodableValue("kind")] = flutter::EncodableValue("image");
      map[flutter::EncodableValue("bytes")] =
          flutter::EncodableValue(std::move(clip.image_bytes));
      map[flutter::EncodableValue("mimeType")] =
          flutter::EncodableValue(std::move(clip.mime_type));
      break;
    }
    case desktop_clipboard::AttachmentKind::kImageTooLarge: {
      map[flutter::EncodableValue("kind")] =
          flutter::EncodableValue("image_too_large");
      break;
    }
    case desktop_clipboard::AttachmentKind::kNone: {
      map[flutter::EncodableValue("kind")] = flutter::EncodableValue("none");
      break;
    }
  }
  result->Success(flutter::EncodableValue(std::move(map)));
}

void FlutterWindow::HandleSetDropEnabled(
    const flutter::EncodableValue* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  bool enabled = false;
  if (args != nullptr) {
    if (const auto* flag = std::get_if<bool>(args)) {
      enabled = *flag;
    }
  }
  if (drop_target_ != nullptr) {
    drop_target_->SetEnabled(enabled);
  }
  result->Success(flutter::EncodableValue(drop_target_ != nullptr));
}

void FlutterWindow::HandleSetAutoStart(
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* raw_enabled = FindValue(args, "enabled");
  const auto* enabled = raw_enabled ? std::get_if<bool>(raw_enabled) : nullptr;
  if (enabled == nullptr) {
    result->Error("invalid_args", "enabled must be a boolean");
    return;
  }
  bool ok = windows_installer::SetAutoStart(*enabled, GetExecutablePath());
  if (!ok) {
    result->Error("registry_failed", "could not update Windows auto-start entry");
    return;
  }
  result->Success(flutter::EncodableValue(true));
}

void FlutterWindow::HandleGetDesktopInstallInfo(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  auto info = windows_installer::GetInstallInfo(GetExecutablePath());
  flutter::EncodableMap map;
  map[flutter::EncodableValue("installed")] =
      flutter::EncodableValue(info.installed);
  map[flutter::EncodableValue("exePath")] =
      flutter::EncodableValue(Utf8FromUtf16(info.exe_path.c_str()));
  map[flutter::EncodableValue("installDir")] =
      flutter::EncodableValue(Utf8FromUtf16(info.install_dir.c_str()));
  map[flutter::EncodableValue("freeBytes")] =
      flutter::EncodableValue(info.free_bytes);
  result->Success(flutter::EncodableValue(std::move(map)));
}

void FlutterWindow::HandleLaunchDesktopInstaller(
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* raw_path = FindString(args, "path");
  if (raw_path == nullptr || raw_path->empty()) {
    result->Error("invalid_args", "path is required");
    return;
  }
  std::wstring installer_path;
  if (!Utf16FromUtf8(*raw_path, &installer_path)) {
    result->Error("invalid_args", "path is not valid UTF-8");
    return;
  }
  bool silent = false;
  if (const auto* raw_silent = FindValue(args, "silent")) {
    if (const auto* flag = std::get_if<bool>(raw_silent)) {
      silent = *flag;
    }
  }
  std::wstring install_dir;
  if (const auto* raw_dir = FindString(args, "installDir")) {
    if (!raw_dir->empty() && !Utf16FromUtf8(*raw_dir, &install_dir)) {
      result->Error("invalid_args", "installDir is not valid UTF-8");
      return;
    }
  }
  auto outcome =
      windows_installer::LaunchInstaller(installer_path, silent, install_dir);
  if (!outcome.ok) {
    result->Error(outcome.error_code, outcome.error_message);
    return;
  }
  result->Success(flutter::EncodableValue(true));
}

void FlutterWindow::HandleRevealInExplorer(
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* raw_path = FindString(args, "path");
  if (raw_path == nullptr || raw_path->empty()) {
    result->Error("invalid_args", "path is required");
    return;
  }
  std::wstring target_path;
  if (!Utf16FromUtf8(*raw_path, &target_path)) {
    result->Error("invalid_args", "path is not valid UTF-8");
    return;
  }
  auto outcome = windows_installer::RevealInExplorer(target_path);
  if (!outcome.ok) {
    result->Error(outcome.error_code, outcome.error_message);
    return;
  }
  result->Success(flutter::EncodableValue(true));
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == kFirewallDoneMessage) {
    std::unique_ptr<firewall::ElevationResult> payload(
        reinterpret_cast<firewall::ElevationResult*>(lparam));
    auto pending = std::move(pending_firewall_result_);
    if (pending && payload) {
      if (payload->status == firewall::ElevationStatus::kAllowed ||
          payload->status == firewall::ElevationStatus::kCancelled) {
        flutter::EncodableMap map;
        map[flutter::EncodableValue("status")] =
            flutter::EncodableValue(payload->code);
        pending->Success(flutter::EncodableValue(map));
      } else {
        pending->Error(payload->code, payload->message);
      }
    }
    return 0;
  }

  if (auto tray_result = tray_.HandleMessage(hwnd, message, wparam, lparam)) {
    return *tray_result;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (alive_->load(std::memory_order_acquire) && flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_DESTROY:
      alive_->store(false, std::memory_order_release);
      ::KillTimer(hwnd, kShowFallbackTimer);
      {
        MSG msg{};
        while (::PeekMessageW(&msg, hwnd, kFirewallDoneMessage,
                              kFirewallDoneMessage, PM_REMOVE)) {
          delete reinterpret_cast<firewall::ElevationResult*>(msg.lParam);
        }
      }
      break;
    case WM_SHOWWINDOW:
      if (wparam) {
        shown_ = true;
        ::KillTimer(hwnd, kShowFallbackTimer);
      }
      break;
    case WM_TIMER:
      if (wparam == kShowFallbackTimer) {
        ::KillTimer(hwnd, kShowFallbackTimer);
        if (!shown_) Show();
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
