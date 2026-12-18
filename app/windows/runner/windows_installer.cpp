#include "windows_installer.h"

#include <shellapi.h>

#include <fstream>
#include <vector>

namespace windows_installer {
namespace {

constexpr wchar_t kRunKeyPath[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kRunValueName[] = L"DSHGo";

std::wstring ParentDirectory(const std::wstring& path) {
  size_t pos = path.find_last_of(L"\\/");
  if (pos == std::wstring::npos) {
    return std::wstring();
  }
  if (pos == 2 && path[1] == L':') {
    return path.substr(0, 3);
  }
  return path.substr(0, pos);
}

bool FileExistsRegular(const std::wstring& path) {
  if (path.empty()) return false;
  DWORD attrs = ::GetFileAttributesW(path.c_str());
  return attrs != INVALID_FILE_ATTRIBUTES &&
         (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

bool PathExistsAny(const std::wstring& path) {
  if (path.empty()) return false;
  return ::GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES;
}

bool EndsWithExe(const std::wstring& path) {
  if (path.size() < 4) return false;
  const wchar_t* ext = path.c_str() + (path.size() - 4);
  return ::_wcsicmp(ext, L".exe") == 0;
}

bool HasPeMagic(const std::wstring& path) {
  HANDLE handle = ::CreateFileW(path.c_str(), GENERIC_READ,
                                FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                                OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    return false;
  }
  unsigned char header[2] = {0, 0};
  DWORD read = 0;
  BOOL ok = ::ReadFile(handle, header, 2, &read, nullptr);
  ::CloseHandle(handle);
  return ok && read == 2 && header[0] == 'M' && header[1] == 'Z';
}

bool ContainsUnsafeArgChar(const std::wstring& value) {
  for (wchar_t ch : value) {
    if (ch == L'"' || ch < 0x20) {
      return true;
    }
  }
  return false;
}

std::wstring StripTrailingSlash(std::wstring path) {
  while (path.size() > 3 &&
         (path.back() == L'\\' || path.back() == L'/')) {
    path.pop_back();
  }
  return path;
}

}  // namespace

bool GetAutoStart() {
  HKEY key = nullptr;
  if (::RegOpenKeyExW(HKEY_CURRENT_USER, kRunKeyPath, 0, KEY_QUERY_VALUE,
                      &key) != ERROR_SUCCESS) {
    return false;
  }
  DWORD type = 0;
  DWORD size = 0;
  LONG query = ::RegQueryValueExW(key, kRunValueName, nullptr, &type, nullptr,
                                  &size);
  ::RegCloseKey(key);
  return query == ERROR_SUCCESS &&
         (type == REG_SZ || type == REG_EXPAND_SZ) &&
         size > sizeof(wchar_t);
}

bool SetAutoStart(bool enabled, const std::wstring& exe_path) {
  HKEY key = nullptr;
  LONG open = ::RegCreateKeyExW(HKEY_CURRENT_USER, kRunKeyPath, 0, nullptr,
                                REG_OPTION_NON_VOLATILE, KEY_SET_VALUE, nullptr,
                                &key, nullptr);
  if (open != ERROR_SUCCESS) {
    return false;
  }

  LONG status = ERROR_SUCCESS;
  if (enabled) {
    if (exe_path.empty()) {
      ::RegCloseKey(key);
      return false;
    }
    std::wstring command = L"\"" + exe_path + L"\" --minimized";
    DWORD bytes = static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t));
    status = ::RegSetValueExW(
        key, kRunValueName, 0, REG_SZ,
        reinterpret_cast<const BYTE*>(command.c_str()), bytes);
  } else {
    status = ::RegDeleteValueW(key, kRunValueName);
    if (status == ERROR_FILE_NOT_FOUND) {
      status = ERROR_SUCCESS;
    }
  }
  ::RegCloseKey(key);
  return status == ERROR_SUCCESS;
}

InstallInfo GetInstallInfo(const std::wstring& exe_path) {
  InstallInfo info;
  info.exe_path = exe_path;
  info.install_dir = ParentDirectory(exe_path);
  if (!info.install_dir.empty()) {
    std::wstring marker = info.install_dir + L"\\.installed";
    std::wstring uninstaller = info.install_dir + L"\\unins000.exe";
    info.installed =
        FileExistsRegular(marker) || FileExistsRegular(uninstaller);

    // Measure free space on the OS temp volume where downloads land (not installDir,
    // which may live on a separate drive). Fall back to installDir if unavailable.
    wchar_t temp_dir[MAX_PATH + 1] = {};
    DWORD temp_len = ::GetTempPathW(MAX_PATH, temp_dir);
    const wchar_t* space_path = (temp_len > 0 && temp_len < MAX_PATH)
                                    ? temp_dir
                                    : info.install_dir.c_str();
    ULARGE_INTEGER free_avail{};
    if (::GetDiskFreeSpaceExW(space_path, &free_avail, nullptr, nullptr)) {
      info.free_bytes = static_cast<int64_t>(free_avail.QuadPart);
    }
  }
  return info;
}

LaunchResult LaunchInstaller(const std::wstring& installer_path,
                             bool silent,
                             const std::wstring& install_dir) {
  if (installer_path.empty() || ContainsUnsafeArgChar(installer_path)) {
    return {false, "invalid_path", "installer path is empty or invalid"};
  }
  if (!FileExistsRegular(installer_path)) {
    return {false, "not_found", "installer file does not exist"};
  }
  if (!EndsWithExe(installer_path)) {
    return {false, "invalid_type", "installer must be a .exe file"};
  }
  if (!HasPeMagic(installer_path)) {
    return {false, "invalid_pe", "installer is not a valid Windows executable"};
  }

  std::wstring params;
  if (silent) {
    // Preserve the live Windows auto-start state instead of letting Setup's
    // UsePreviousTasks re-enable an entry the user disabled in Settings.
    std::wstring autostart_task =
        GetAutoStart() ? L"/MERGETASKS=autostart" : L"/MERGETASKS=!autostart";
    params = L"/SILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS " +
             autostart_task + L" /relaunch=1 /waitpid=" +
             std::to_wstring(::GetCurrentProcessId());
  } else {
    params = L"/CLOSEAPPLICATIONS /RESTARTAPPLICATIONS";
  }

  if (!install_dir.empty()) {
    if (ContainsUnsafeArgChar(install_dir)) {
      return {false, "invalid_dir", "installDir contains invalid characters"};
    }
    params += L" /DIR=\"" + StripTrailingSlash(install_dir) + L"\"";
  }

  SHELLEXECUTEINFOW sei{};
  sei.cbSize = sizeof(sei);
  sei.fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_FLAG_NO_UI;
  sei.lpVerb = L"open";
  sei.lpFile = installer_path.c_str();
  sei.lpParameters = params.c_str();
  sei.nShow = SW_SHOWNORMAL;

  if (!::ShellExecuteExW(&sei)) {
    DWORD err = ::GetLastError();
    if (err == ERROR_CANCELLED) {
      return {false, "cancelled", "installer elevation was cancelled"};
    }
    return {false, "launch_failed",
            "ShellExecuteExW failed with error " + std::to_string(err)};
  }
  if (sei.hProcess != nullptr) {
    ::CloseHandle(sei.hProcess);
  }
  return {true, "", ""};
}

LaunchResult RevealInExplorer(const std::wstring& target_path) {
  if (target_path.empty() || ContainsUnsafeArgChar(target_path)) {
    return {false, "invalid_path", "target path is empty or invalid"};
  }
  if (!PathExistsAny(target_path)) {
    return {false, "not_found", "target path does not exist"};
  }
  std::wstring params = L"/select,\"" + target_path + L"\"";
  SHELLEXECUTEINFOW sei{};
  sei.cbSize = sizeof(sei);
  sei.fMask = SEE_MASK_FLAG_NO_UI;
  sei.lpVerb = L"open";
  sei.lpFile = L"explorer.exe";
  sei.lpParameters = params.c_str();
  sei.nShow = SW_SHOWNORMAL;
  if (!::ShellExecuteExW(&sei)) {
    DWORD err = ::GetLastError();
    return {false, "launch_failed",
            "explorer.exe failed with error " + std::to_string(err)};
  }
  return {true, "", ""};
}

}  // namespace windows_installer
