#include "render_config.h"

#include <cstdio>
#include <limits>
#include <set>

#include "firewall_elevation.h"

namespace render_config {
namespace {

std::string TrimAscii(const std::string& input) {
  size_t start = 0;
  while (start < input.size() &&
         (input[start] == ' ' || input[start] == '\t' || input[start] == '\r' ||
          input[start] == '\n')) {
    ++start;
  }
  size_t end = input.size();
  while (end > start &&
         (input[end - 1] == ' ' || input[end - 1] == '\t' ||
          input[end - 1] == '\r' || input[end - 1] == '\n')) {
    --end;
  }
  return input.substr(start, end - start);
}

std::wstring TrimWide(const std::wstring& input) {
  size_t start = 0;
  while (start < input.size() &&
         (input[start] == L' ' || input[start] == L'\t' ||
          input[start] == L'\r' || input[start] == L'\n')) {
    ++start;
  }
  size_t end = input.size();
  while (end > start &&
         (input[end - 1] == L' ' || input[end - 1] == L'\t' ||
          input[end - 1] == L'\r' || input[end - 1] == L'\n')) {
    --end;
  }
  return input.substr(start, end - start);
}

bool EqualsAsciiIgnoreCase(const std::string& a, const char* b) {
  size_t i = 0;
  for (; i < a.size() && b[i] != '\0'; ++i) {
    char ca = a[i];
    char cb = b[i];
    if (ca >= 'A' && ca <= 'Z') ca = static_cast<char>(ca - 'A' + 'a');
    if (cb >= 'A' && cb <= 'Z') cb = static_cast<char>(cb - 'A' + 'a');
    if (ca != cb) return false;
  }
  return i == a.size() && b[i] == '\0';
}

bool EqualsWideAsciiIgnoreCase(const std::wstring& a, const wchar_t* b) {
  size_t i = 0;
  for (; i < a.size() && b[i] != L'\0'; ++i) {
    wchar_t ca = a[i];
    wchar_t cb = b[i];
    if (ca >= L'A' && ca <= L'Z') ca = static_cast<wchar_t>(ca - L'A' + L'a');
    if (cb >= L'A' && cb <= L'Z') cb = static_cast<wchar_t>(cb - L'A' + L'a');
    if (ca != cb) return false;
  }
  return i == a.size() && b[i] == L'\0';
}

bool ParsePositiveDword(const std::string& text, DWORD* out) {
  if (text.empty() || text.size() > 10) {
    return false;
  }
  unsigned long long value = 0;
  for (char c : text) {
    if (c < '0' || c > '9') {
      return false;
    }
    value = value * 10 + static_cast<unsigned long long>(c - '0');
    if (value > std::numeric_limits<DWORD>::max()) {
      return false;
    }
  }
  if (value == 0) {
    return false;
  }
  *out = static_cast<DWORD>(value);
  return true;
}

std::string WideToUtf8Safe(const std::wstring& wide) {
  if (wide.empty()) {
    return std::string();
  }
  int len = ::WideCharToMultiByte(CP_UTF8, 0, wide.data(),
                                  static_cast<int>(wide.size()), nullptr, 0,
                                  nullptr, nullptr);
  if (len <= 0) {
    return std::string();
  }
  std::string out(static_cast<size_t>(len), '\0');
  int written = ::WideCharToMultiByte(CP_UTF8, 0, wide.data(),
                                      static_cast<int>(wide.size()), out.data(),
                                      len, nullptr, nullptr);
  if (written <= 0) {
    return std::string();
  }
  return out;
}

std::wstring JoinProfileFile(const std::wstring& appdata,
                             const wchar_t* filename) {
  if (appdata.empty()) {
    return std::wstring();
  }
  std::wstring base = appdata;
  while (!base.empty() && (base.back() == L'\\' || base.back() == L'/')) {
    base.pop_back();
  }
  if (base.empty()) {
    return std::wstring();
  }
  return base + L"\\DSH Go\\DSH Go\\" + filename;
}

bool EnsureParentDirectories(const std::wstring& file_path) {
  size_t last_sep = file_path.find_last_of(L"\\/");
  if (last_sep == std::wstring::npos) {
    return true;
  }
  std::wstring dir = file_path.substr(0, last_sep);
  if (dir.empty()) {
    return true;
  }
  size_t pos = 0;
  // Skip drive prefix like "C:\".
  if (dir.size() >= 3 && dir[1] == L':' &&
      (dir[2] == L'\\' || dir[2] == L'/')) {
    pos = 3;
  }
  while (pos <= dir.size()) {
    size_t next = dir.find_first_of(L"\\/", pos);
    std::wstring prefix =
        (next == std::wstring::npos) ? dir : dir.substr(0, next);
    if (!prefix.empty()) {
      DWORD attrs = ::GetFileAttributesW(prefix.c_str());
      if (attrs == INVALID_FILE_ATTRIBUTES) {
        if (!::CreateDirectoryW(prefix.c_str(), nullptr) &&
            ::GetLastError() != ERROR_ALREADY_EXISTS) {
          return false;
        }
      } else if ((attrs & FILE_ATTRIBUTE_DIRECTORY) == 0) {
        return false;
      }
    }
    if (next == std::wstring::npos) {
      break;
    }
    pos = next + 1;
  }
  return true;
}

std::wstring ReadEnvVarInternal(const wchar_t* name, bool* present) {
  DWORD required = ::GetEnvironmentVariableW(name, nullptr, 0);
  if (required == 0) {
    if (present != nullptr) {
      *present = (::GetLastError() != ERROR_ENVVAR_NOT_FOUND);
    }
    return std::wstring();
  }
  if (present != nullptr) {
    *present = true;
  }
  std::wstring value(required, L'\0');
  DWORD written = ::GetEnvironmentVariableW(name, value.data(), required);
  if (written == 0 || written >= required) {
    return std::wstring();
  }
  value.resize(written);
  return value;
}

bool WriteAllBytes(HANDLE file, const std::string& data) {
  size_t offset = 0;
  while (offset < data.size()) {
    DWORD chunk = static_cast<DWORD>(
        (data.size() - offset > 65536) ? 65536 : (data.size() - offset));
    DWORD written = 0;
    if (!::WriteFile(file, data.data() + offset, chunk, &written, nullptr) ||
        written == 0) {
      return false;
    }
    offset += written;
  }
  return true;
}

std::string FormatUtcTimestamp() {
  SYSTEMTIME st{};
  ::GetSystemTime(&st);
  char buf[32];
  std::snprintf(buf, sizeof(buf), "%04u-%02u-%02uT%02u:%02u:%02uZ", st.wYear,
                st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond);
  return std::string(buf);
}

}  // namespace

const char* SavedModeName(SavedMode mode) {
  return mode == SavedMode::kSoftware ? "software" : "auto";
}

const char* EffectiveModeName(EffectiveMode mode) {
  return mode == EffectiveMode::kSoftware ? "software" : "hardware";
}

const char* SourceName(Source source) {
  switch (source) {
    case Source::kDefault:
      return "default";
    case Source::kConfig:
      return "config";
    case Source::kEnv:
      return "env";
    case Source::kCli:
      return "cli";
  }
  return "default";
}

SavedMode ParseSavedMode(const std::string& content) {
  std::string trimmed = TrimAscii(content);
  if (EqualsAsciiIgnoreCase(trimmed, "software")) {
    return SavedMode::kSoftware;
  }
  return SavedMode::kAuto;
}

bool TryParseSavedModeStrict(const std::string& value, SavedMode* out) {
  if (out == nullptr) {
    return false;
  }
  std::string trimmed = TrimAscii(value);
  if (EqualsAsciiIgnoreCase(trimmed, "software")) {
    *out = SavedMode::kSoftware;
    return true;
  }
  if (EqualsAsciiIgnoreCase(trimmed, "auto")) {
    *out = SavedMode::kAuto;
    return true;
  }
  return false;
}

Resolution Resolve(const std::vector<std::string>& args,
                   const std::wstring& env_angle_platform,
                   SavedMode saved_mode) {
  Resolution res;
  res.saved = saved_mode;

  enum class CliOverride { kNone, kSoftware, kHardware };
  CliOverride cli_override = CliOverride::kNone;

  for (size_t i = 0; i < args.size(); ++i) {
    const std::string& arg = args[i];
    if (arg == kFlagSoftwareRender) {
      cli_override = CliOverride::kSoftware;
    } else if (arg == kFlagHardwareRender) {
      cli_override = CliOverride::kHardware;
    } else if (arg == kFlagFallbackRetry) {
      res.is_fallback_retry = true;
    } else if (arg == kFlagWaitPid && i + 1 < args.size()) {
      DWORD pid = 0;
      if (ParsePositiveDword(args[i + 1], &pid)) {
        res.wait_pid = pid;
      }
      ++i;
    }
  }

  if (cli_override == CliOverride::kSoftware) {
    res.effective = EffectiveMode::kSoftware;
    res.source = Source::kCli;
    res.angle_platform = kSwiftShaderValue;
    res.set_env = true;
    return res;
  }
  if (cli_override == CliOverride::kHardware) {
    res.effective = EffectiveMode::kHardware;
    res.source = Source::kCli;
    res.angle_platform.clear();
    res.clear_env = true;
    return res;
  }

  std::wstring trimmed_env = TrimWide(env_angle_platform);
  if (!trimmed_env.empty()) {
    res.effective = EqualsWideAsciiIgnoreCase(trimmed_env, kSwiftShaderValue)
                        ? EffectiveMode::kSoftware
                        : EffectiveMode::kHardware;
    res.source = Source::kEnv;
    res.angle_platform = trimmed_env;
    return res;
  }

  if (saved_mode == SavedMode::kSoftware) {
    res.effective = EffectiveMode::kSoftware;
    res.source = Source::kConfig;
    res.angle_platform = kSwiftShaderValue;
    res.set_env = true;
    return res;
  }

  res.effective = EffectiveMode::kHardware;
  res.source = Source::kDefault;
  return res;
}

std::vector<std::string> FilterDartArguments(
    const std::vector<std::string>& args) {
  std::vector<std::string> filtered;
  filtered.reserve(args.size());
  for (size_t i = 0; i < args.size(); ++i) {
    if (args[i] == kFlagFallbackRetry) {
      continue;
    }
    if (args[i] == kFlagWaitPid) {
      if (i + 1 < args.size()) {
        ++i;
      }
      continue;
    }
    filtered.push_back(args[i]);
  }
  return filtered;
}

std::wstring ConfigFilePath(const std::wstring& appdata) {
  return JoinProfileFile(appdata, L"render_mode.txt");
}

std::wstring DiagLogPath(const std::wstring& appdata) {
  return JoinProfileFile(appdata, L"render_diag.log");
}

SavedMode ReadSavedMode(const std::wstring& config_path) {
  if (config_path.empty()) {
    return SavedMode::kAuto;
  }
  HANDLE file = ::CreateFileW(
      config_path.c_str(), GENERIC_READ,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
      OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return SavedMode::kAuto;
  }
  char buffer[64] = {};
  DWORD bytes_read = 0;
  BOOL ok = ::ReadFile(file, buffer, sizeof(buffer) - 1, &bytes_read, nullptr);
  ::CloseHandle(file);
  if (!ok || bytes_read == 0) {
    return SavedMode::kAuto;
  }
  return ParseSavedMode(std::string(buffer, bytes_read));
}

bool WriteSavedMode(const std::wstring& config_path, SavedMode mode) {
  if (config_path.empty()) {
    return false;
  }
  if (!EnsureParentDirectories(config_path)) {
    return false;
  }
  std::wstring temp_path =
      config_path + L".tmp." + std::to_wstring(::GetCurrentProcessId());
  HANDLE file = ::CreateFileW(temp_path.c_str(), GENERIC_WRITE, 0, nullptr,
                              CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return false;
  }
  std::string payload = std::string(SavedModeName(mode)) + "\n";
  bool wrote = WriteAllBytes(file, payload) && (::FlushFileBuffers(file) != FALSE);
  ::CloseHandle(file);
  if (!wrote) {
    ::DeleteFileW(temp_path.c_str());
    return false;
  }
  if (!::MoveFileExW(temp_path.c_str(), config_path.c_str(),
                     MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
    ::DeleteFileW(temp_path.c_str());
    return false;
  }
  return true;
}

bool ApplyEnvironment(const Resolution& resolution) {
  if (resolution.set_env) {
    return ::SetEnvironmentVariableW(kAnglePlatformEnv,
                                     resolution.angle_platform.c_str()) != FALSE;
  }
  if (resolution.clear_env) {
    return ::SetEnvironmentVariableW(kAnglePlatformEnv, nullptr) != FALSE;
  }
  return true;
}

void WaitForProcessExit(DWORD pid, DWORD timeout_ms) {
  if (pid == 0 || pid == ::GetCurrentProcessId()) {
    return;
  }
  HANDLE proc = ::OpenProcess(SYNCHRONIZE, FALSE, pid);
  if (proc == nullptr) {
    return;
  }
  ::WaitForSingleObject(proc, timeout_ms);
  ::CloseHandle(proc);
}

std::wstring BuildRelaunchCommandLine(const std::wstring& exe_path,
                                      DWORD wait_pid,
                                      bool software_fallback_retry) {
  std::wstring cmd = firewall::QuoteWin32Arg(exe_path);
  if (software_fallback_retry) {
    cmd += L" --software-render --render-fallback-retry";
  }
  if (wait_pid != 0) {
    cmd += L" --wait-pid ";
    cmd += std::to_wstring(wait_pid);
  }
  return cmd;
}

bool RelaunchSelf(const std::wstring& exe_path,
                  DWORD wait_pid,
                  bool clear_angle_env,
                  bool software_fallback_retry) {
  if (exe_path.empty()) {
    return false;
  }
  bool had_env = false;
  std::wstring previous_env;
  if (clear_angle_env) {
    previous_env = ReadEnvVarInternal(kAnglePlatformEnv, &had_env);
    ::SetEnvironmentVariableW(kAnglePlatformEnv, nullptr);
  }

  std::wstring cmd =
      BuildRelaunchCommandLine(exe_path, wait_pid, software_fallback_retry);
  STARTUPINFOW si{};
  si.cb = sizeof(si);
  PROCESS_INFORMATION pi{};
  BOOL ok = ::CreateProcessW(exe_path.c_str(), cmd.data(), nullptr, nullptr,
                             FALSE, 0, nullptr, nullptr, &si, &pi);

  if (clear_angle_env && !ok) {
    ::SetEnvironmentVariableW(kAnglePlatformEnv,
                              had_env ? previous_env.c_str() : nullptr);
  }
  if (!ok) {
    return false;
  }
  ::CloseHandle(pi.hThread);
  ::CloseHandle(pi.hProcess);
  return true;
}

std::vector<std::string> EnumerateDisplayAdapters() {
  std::vector<std::string> adapters;
  std::set<std::string> seen;
  for (DWORD i = 0; i < 16; ++i) {
    DISPLAY_DEVICEW dd{};
    dd.cb = sizeof(dd);
    if (!::EnumDisplayDevicesW(nullptr, i, &dd, 0)) {
      break;
    }
    if (dd.DeviceString[0] == L'\0') {
      continue;
    }
    bool active = (dd.StateFlags & DISPLAY_DEVICE_ACTIVE) != 0;
    bool primary = (dd.StateFlags & DISPLAY_DEVICE_PRIMARY_DEVICE) != 0;
    std::string entry = WideToUtf8Safe(dd.DeviceString);
    if (entry.empty()) {
      continue;
    }
    entry += active ? " [active" : " [inactive";
    if (primary) {
      entry += ",primary";
    }
    entry += "]";
    if (seen.insert(entry).second) {
      adapters.push_back(std::move(entry));
    }
  }
  return adapters;
}

void WriteStartupDiag(const std::wstring& diag_path,
                      const Resolution& resolution) {
  if (diag_path.empty()) {
    return;
  }
  if (!EnsureParentDirectories(diag_path)) {
    return;
  }
  HANDLE file = ::CreateFileW(diag_path.c_str(), GENERIC_WRITE, FILE_SHARE_READ,
                              nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL,
                              nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return;
  }
  std::string out;
  out.reserve(512);
  out += "timestamp=" + FormatUtcTimestamp() + "\n";
  out += "pid=" + std::to_string(::GetCurrentProcessId()) + "\n";
  out += std::string("saved_mode=") + SavedModeName(resolution.saved) + "\n";
  out += std::string("effective_mode=") +
         EffectiveModeName(resolution.effective) + "\n";
  out += std::string("source=") + SourceName(resolution.source) + "\n";
  out += "angle_platform=" +
         (resolution.angle_platform.empty()
              ? std::string("default")
              : WideToUtf8Safe(resolution.angle_platform)) +
         "\n";
  out += "impeller=disabled\n";
  out += std::string("fallback_retry=") +
         (resolution.is_fallback_retry ? "true" : "false") + "\n";
  for (const auto& adapter : EnumerateDisplayAdapters()) {
    out += "adapter=" + adapter + "\n";
  }
  WriteAllBytes(file, out);
  ::CloseHandle(file);
}

void AppendDiagEvent(const std::wstring& diag_path, const std::string& event) {
  if (diag_path.empty() || event.empty()) {
    return;
  }
  HANDLE file = ::CreateFileW(diag_path.c_str(), FILE_APPEND_DATA,
                              FILE_SHARE_READ, nullptr, OPEN_ALWAYS,
                              FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return;
  }
  std::string line = "event=" + event + " at=" + FormatUtcTimestamp() + "\n";
  WriteAllBytes(file, line);
  ::CloseHandle(file);
}

}  // namespace render_config
