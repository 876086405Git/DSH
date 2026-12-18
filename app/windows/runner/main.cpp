#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <functional>
#include <string>

#include "firewall_elevation.h"
#include "flutter_window.h"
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
HANDLE AcquireSingleInstance() {
  std::wstring appdata = ReadEnvVar(L"APPDATA");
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

  HANDLE instance_mutex = AcquireSingleInstance();
  if (instance_mutex == nullptr) {
    BringFirstWindowForward();
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  // Disable Impeller on Windows: Flutter's OpenGL ES backend over ANGLE leaks
  // gigabytes of host RAM and stalls rasterization on Intel iGPUs; Skia matches
  // the UI look at a fraction of the memory and frame time.
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"DSH Go", origin, size)) {
    ::CoUninitialize();
    ::CloseHandle(instance_mutex);
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  ::CloseHandle(instance_mutex);
  return EXIT_SUCCESS;
}
