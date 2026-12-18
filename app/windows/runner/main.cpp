#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <ole2.h>
#include <windows.h>

#include <functional>
#include <string>

#include "firewall_elevation.h"
#include "flutter_window.h"
#include "render_config.h"
#include "utils.h"

namespace {

std::wstring ReadEnvVar(const wchar_t* name) {
  DWORD required = ::GetEnvironmentVariableW(name, nullptr, 0);
  if (required == 0) {
    return std::wstring();
  }
  std::wstring value(required, L'\0');
  DWORD written = ::GetEnvironmentVariableW(name, value.data(), required);
  if (written == 0 || written >= required) {
    return std::wstring();
  }
  value.resize(written);
  return value;
}

// One window per user profile: a second start brings the first one forward (from the
// tray too) instead of opening another. The profile is part of the name so a copy run
// on a throwaway APPDATA, as the tests do, is its own app.
HANDLE AcquireSingleInstance(const std::wstring& appdata) {
  std::wstring name =
      L"Local\\DshGoDesktop-" + std::to_wstring(std::hash<std::wstring>{}(appdata));
  HANDLE mutex = ::CreateMutexW(nullptr, TRUE, name.c_str());
  if (mutex != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    ::CloseHandle(mutex);
    return nullptr;
  }
  return mutex;
}

void BringFirstWindowForward() {
  HWND window = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"DSH Go");
  if (window == nullptr) return;
  // Hidden to the tray, minimised or behind: show, restore, then ask for the foreground.
  ::ShowWindow(window, ::IsIconic(window) ? SW_RESTORE : SW_SHOW);
  ::SetForegroundWindow(window);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Elevated firewall helper mode: runs before single-instance locking and
  // Flutter initialization so it never touches APPDATA or opens a window.
  if (std::optional<int> exit_code = firewall::MaybeRunHelper()) {
    return *exit_code;
  }

  std::vector<std::string> command_line_arguments = GetCommandLineArguments();
  std::wstring appdata = ReadEnvVar(L"APPDATA");
  std::wstring config_path = render_config::ConfigFilePath(appdata);
  std::wstring diag_path = render_config::DiagLogPath(appdata);
  std::wstring env_angle = ReadEnvVar(render_config::kAnglePlatformEnv);
  render_config::SavedMode saved_mode = render_config::ReadSavedMode(config_path);
  render_config::Resolution render_resolution =
      render_config::Resolve(command_line_arguments, env_angle, saved_mode);

  // During a controlled render-mode switch or fallback restart, wait for the
  // exiting instance to release its single-instance mutex before acquiring it.
  if (render_resolution.wait_pid != 0) {
    render_config::WaitForProcessExit(render_resolution.wait_pid);
  }

  HANDLE instance_mutex = AcquireSingleInstance(appdata);
  if (instance_mutex == nullptr) {
    BringFirstWindowForward();
    return EXIT_SUCCESS;
  }

  // Must run before FlutterViewController initializes ANGLE so software
  // fallback (ANGLE_DEFAULT_PLATFORM=swiftshader) takes effect on EGL init.
  render_config::ApplyEnvironment(render_resolution);
  render_config::WriteStartupDiag(diag_path, render_resolution);

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize OLE (which also initializes STA COM) so plugins, WIC, and
  // RegisterDragDrop are available on this UI thread.
  const HRESULT ole_hr = ::OleInitialize(nullptr);

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(
      render_config::FilterDartArguments(command_line_arguments));

  // Disable Impeller on Windows: Flutter's OpenGL ES backend over ANGLE leaks
  // gigabytes of host RAM and stalls rasterization on Intel iGPUs; Skia matches
  // the UI look at a fraction of the memory and frame time.
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  bool start_minimized = false;
  for (const auto& arg : command_line_arguments) {
    if (arg == "--minimized") {
      start_minimized = true;
      break;
    }
  }

  int exit_code = EXIT_SUCCESS;
  {
    // Destroy FlutterWindow (drop target, tray, channel, engine, HWND) before OleUninitialize.
    FlutterWindow window(project, render_resolution, config_path, diag_path,
                         start_minimized);
    Win32Window::Point origin(10, 10);
    Win32Window::Size size(1280, 720);
    if (!window.Create(L"DSH Go", origin, size)) {
      render_config::AppendDiagEvent(diag_path, "window_create=failed");
      // Hard EGL/ANGLE init failure on default hardware rendering: retry once
      // with SwiftShader without altering healthy GPUs or persisting blindly.
      if (render_resolution.source == render_config::Source::kDefault &&
          !render_resolution.is_fallback_retry) {
        std::wstring exe_path = GetExecutablePath();
        if (render_config::RelaunchSelf(exe_path, ::GetCurrentProcessId(),
                                        /*clear_angle_env=*/true,
                                        /*software_fallback_retry=*/true)) {
          render_config::AppendDiagEvent(diag_path, "fallback_relaunch=started");
        }
      }
      exit_code = EXIT_FAILURE;
    } else {
      window.SetQuitOnClose(true);

      ::MSG msg;
      while (::GetMessage(&msg, nullptr, 0, 0)) {
        ::TranslateMessage(&msg);
        ::DispatchMessage(&msg);
      }
    }
  }

  if (SUCCEEDED(ole_hr)) {
    ::OleUninitialize();
  }
  ::CloseHandle(instance_mutex);
  return exit_code;
}
