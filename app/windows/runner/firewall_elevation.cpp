#include "firewall_elevation.h"

#include <objbase.h>
#include <shellapi.h>

#include <cwctype>

namespace firewall {
namespace {

constexpr DWORD kProcessTimeoutMs = 30000;
constexpr DWORD kHelperTimeoutMs = 100000;

bool IsAsciiAlpha(wchar_t ch) {
  return (ch >= L'A' && ch <= L'Z') || (ch >= L'a' && ch <= L'z');
}

bool EndsWithNodeExe(const std::wstring& path) {
  size_t slash = path.find_last_of(L'\\');
  if (slash == std::wstring::npos) {
    return false;
  }
  constexpr wchar_t kTarget[] = L"node.exe";
  constexpr size_t kTargetLen = 8;
  std::wstring base = path.substr(slash + 1);
  if (base.size() != kTargetLen) {
    return false;
  }
  for (size_t i = 0; i < kTargetLen; ++i) {
    wchar_t c = base[i];
    if (c >= L'A' && c <= L'Z') {
      c = static_cast<wchar_t>(c - L'A' + L'a');
    }
    if (c != kTarget[i]) {
      return false;
    }
  }
  return true;
}

std::wstring GetSystemNetshPath() {
  UINT required = ::GetSystemDirectoryW(nullptr, 0);
  if (required == 0) {
    return std::wstring();
  }
  std::wstring dir(required, L'\0');
  UINT written = ::GetSystemDirectoryW(dir.data(), required);
  if (written == 0 || written >= required) {
    return std::wstring();
  }
  dir.resize(written);
  if (!dir.empty() && dir.back() != L'\\') {
    dir.push_back(L'\\');
  }
  dir += L"netsh.exe";
  return dir;
}

// Runs netsh directly via CreateProcessW without any shell intermediary.
bool RunNetshCommand(const std::wstring& netsh_exe,
                     const std::wstring& command_line,
                     DWORD* exit_code) {
  STARTUPINFOW si{};
  si.cb = sizeof(si);
  PROCESS_INFORMATION pi{};
  std::wstring mutable_cmd = command_line;
  BOOL ok = ::CreateProcessW(
      netsh_exe.c_str(), mutable_cmd.data(), nullptr, nullptr, FALSE,
      CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi);
  if (!ok) {
    return false;
  }
  DWORD wait = ::WaitForSingleObject(pi.hProcess, kProcessTimeoutMs);
  DWORD code = 1;
  bool finished = (wait == WAIT_OBJECT_0) &&
                  (::GetExitCodeProcess(pi.hProcess, &code) != FALSE);
  if (wait == WAIT_TIMEOUT) {
    ::TerminateProcess(pi.hProcess, 1);
  }
  ::CloseHandle(pi.hThread);
  ::CloseHandle(pi.hProcess);
  if (exit_code != nullptr) {
    *exit_code = finished ? code : WAIT_TIMEOUT;
  }
  return finished;
}

}  // namespace

PathValidation ValidateNodeProgramPath(const std::wstring& raw_path) {
  PathValidation out;
  if (raw_path.empty() || raw_path.size() > 32767) {
    out.error_code = "invalid_program";
    out.error_message = "program path is empty or too long";
    return out;
  }
  if (std::iswspace(raw_path.front()) || std::iswspace(raw_path.back())) {
    out.error_code = "invalid_program";
    out.error_message = "program path has leading or trailing whitespace";
    return out;
  }
  if (raw_path.size() < 4 || !IsAsciiAlpha(raw_path[0]) || raw_path[1] != L':' ||
      (raw_path[2] != L'\\' && raw_path[2] != L'/')) {
    out.error_code = "invalid_program";
    out.error_message = "program path must be a local drive path";
    return out;
  }

  std::wstring cleaned;
  cleaned.reserve(raw_path.size());
  for (size_t i = 0; i < raw_path.size(); ++i) {
    wchar_t ch = raw_path[i];
    // Reject control characters, quotes, shell redirection/wildcard chars, and
    // extra colons (NTFS alternate data streams).
    if (ch < 0x20 || ch == 0x7F || ch == L'"' || ch == L'<' || ch == L'>' ||
        ch == L'|' || ch == L'*' || ch == L'?' || (ch == L':' && i != 1)) {
      out.error_code = "invalid_program";
      out.error_message = "program path contains forbidden characters";
      return out;
    }
    cleaned.push_back(ch == L'/' ? L'\\' : ch);
  }

  DWORD needed = ::GetFullPathNameW(cleaned.c_str(), 0, nullptr, nullptr);
  if (needed == 0 || needed > 32767) {
    out.error_code = "invalid_program";
    out.error_message = "program path could not be normalized";
    return out;
  }
  std::wstring canonical(needed, L'\0');
  DWORD written = ::GetFullPathNameW(cleaned.c_str(), needed, canonical.data(),
                                     nullptr);
  if (written == 0 || written >= needed) {
    out.error_code = "invalid_program";
    out.error_message = "program path could not be normalized";
    return out;
  }
  canonical.resize(written);

  if (canonical.size() < 4 || !IsAsciiAlpha(canonical[0]) ||
      canonical[1] != L':' || canonical[2] != L'\\' ||
      !EndsWithNodeExe(canonical)) {
    out.error_code = "invalid_program";
    out.error_message = "program path must point to node.exe";
    return out;
  }

  out.ok = true;
  out.normalized = std::move(canonical);
  return out;
}

std::wstring DefaultBundledNodePath(const std::wstring& exe_path) {
  size_t sep = exe_path.find_last_of(L"\\/");
  if (sep == std::wstring::npos) {
    return std::wstring();
  }
  std::wstring dir = exe_path.substr(0, sep);
  for (wchar_t& ch : dir) {
    if (ch == L'/') {
      ch = L'\\';
    }
  }
  return dir + L"\\data\\node\\node.exe";
}

std::wstring QuoteWin32Arg(const std::wstring& arg) {
  if (!arg.empty() &&
      arg.find_first_of(L" \t\n\v\"") == std::wstring::npos) {
    return arg;
  }
  std::wstring quoted;
  quoted.reserve(arg.size() + 4);
  quoted.push_back(L'"');
  size_t backslashes = 0;
  for (wchar_t ch : arg) {
    if (ch == L'\\') {
      ++backslashes;
    } else if (ch == L'"') {
      quoted.append(backslashes * 2 + 1, L'\\');
      quoted.push_back(L'"');
      backslashes = 0;
    } else {
      quoted.append(backslashes, L'\\');
      backslashes = 0;
      quoted.push_back(ch);
    }
  }
  quoted.append(backslashes * 2, L'\\');
  quoted.push_back(L'"');
  return quoted;
}

std::wstring BuildHelperParameters(const std::wstring& normalized_program) {
  return std::wstring(kHelperFlag) + L" " + QuoteWin32Arg(normalized_program);
}

std::vector<std::wstring> BuildNetshCommandLines(
    const std::wstring& netsh_exe,
    const std::wstring& normalized_program) {
  // |normalized_program| is already validated to contain no quotes and end in
  // `node.exe` (never a trailing backslash), so `program="<path>"` parses as a
  // single CommandLineToArgvW token regardless of spaces, parens, or Unicode.
  const std::wstring netsh = QuoteWin32Arg(netsh_exe);
  const std::wstring program_kv = L"program=\"" + normalized_program + L"\"";
  const std::wstring name_kv = std::wstring(L"name=\"") + kRuleName + L"\"";
  return {
      netsh + L" advfirewall firewall delete rule name=all dir=in " +
          program_kv,
      netsh + L" advfirewall firewall delete rule " + name_kv + L" dir=in",
      netsh + L" advfirewall firewall add rule " + name_kv +
          L" dir=in action=allow " + program_kv +
          L" profile=private enable=yes",
  };
}

bool IsRegularFile(const std::wstring& path) {
  DWORD attrs = ::GetFileAttributesW(path.c_str());
  return attrs != INVALID_FILE_ATTRIBUTES &&
         (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

std::optional<int> MaybeRunHelper() {
  int argc = 0;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) {
    return std::nullopt;
  }
  bool is_helper = (argc >= 2 && ::wcscmp(argv[1], kHelperFlag) == 0);
  std::wstring raw_program;
  if (is_helper && argc == 3) {
    raw_program = argv[2];
  }
  ::LocalFree(argv);

  if (!is_helper) {
    return std::nullopt;
  }
  if (argc != 3) {
    return kHelperExitInvalidArgs;
  }

  PathValidation checked = ValidateNodeProgramPath(raw_program);
  if (!checked.ok) {
    return kHelperExitInvalidArgs;
  }
  if (!IsRegularFile(checked.normalized)) {
    return kHelperExitNotFound;
  }
  std::wstring netsh = GetSystemNetshPath();
  if (netsh.empty()) {
    return kHelperExitSpawnFailed;
  }

  const auto commands = BuildNetshCommandLines(netsh, checked.normalized);
  for (size_t i = 0; i < commands.size(); ++i) {
    DWORD exit_code = 1;
    if (!RunNetshCommand(netsh, commands[i], &exit_code)) {
      return kHelperExitSpawnFailed;
    }
    // Delete steps return non-zero when no old/block rule matches; only the
    // final add step must exit 0.
    if (i + 1 == commands.size() && exit_code != 0) {
      return kHelperExitNetshFailed;
    }
  }
  return kHelperExitOk;
}

ElevationResult LaunchElevatedUpdate(HWND parent_hwnd,
                                     const std::wstring& exe_path,
                                     const std::wstring& normalized_program) {
  HRESULT com = ::CoInitializeEx(
      nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
  bool com_initialized = SUCCEEDED(com);

  std::wstring params = BuildHelperParameters(normalized_program);
  SHELLEXECUTEINFOW sei{};
  sei.cbSize = sizeof(sei);
  sei.fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC;
  sei.hwnd = parent_hwnd;
  sei.lpVerb = L"runas";
  sei.lpFile = exe_path.c_str();
  sei.lpParameters = params.c_str();
  sei.nShow = SW_HIDE;

  ElevationResult result;
  if (!::ShellExecuteExW(&sei)) {
    DWORD err = ::GetLastError();
    if (com_initialized) {
      ::CoUninitialize();
    }
    if (err == ERROR_CANCELLED) {
      result.status = ElevationStatus::kCancelled;
      result.code = "cancelled";
      result.message = "UAC elevation cancelled by user";
    } else {
      result.status = ElevationStatus::kFailed;
      result.code = "elevation_failed";
      result.message = "ShellExecuteExW failed with error " + std::to_string(err);
    }
    return result;
  }

  if (sei.hProcess == nullptr) {
    if (com_initialized) {
      ::CoUninitialize();
    }
    result.status = ElevationStatus::kFailed;
    result.code = "elevation_failed";
    result.message = "elevated helper handle unavailable";
    return result;
  }

  DWORD wait = ::WaitForSingleObject(sei.hProcess, kHelperTimeoutMs);
  DWORD exit_code = 1;
  bool got_exit = (wait == WAIT_OBJECT_0) &&
                  (::GetExitCodeProcess(sei.hProcess, &exit_code) != FALSE);
  ::CloseHandle(sei.hProcess);
  if (com_initialized) {
    ::CoUninitialize();
  }

  if (wait == WAIT_TIMEOUT) {
    result.status = ElevationStatus::kTimeout;
    result.code = "timeout";
    result.message = "firewall update timed out";
    return result;
  }
  if (!got_exit) {
    result.status = ElevationStatus::kFailed;
    result.code = "failed";
    result.message = "could not read firewall helper exit status";
    return result;
  }
  if (exit_code == static_cast<DWORD>(kHelperExitOk)) {
    result.status = ElevationStatus::kAllowed;
    result.code = "allowed";
    return result;
  }
  if (exit_code == static_cast<DWORD>(kHelperExitInvalidArgs)) {
    result.status = ElevationStatus::kInvalidProgram;
    result.code = "invalid_program";
    result.message = "firewall helper rejected program path";
    return result;
  }
  if (exit_code == static_cast<DWORD>(kHelperExitNotFound)) {
    result.status = ElevationStatus::kNotFound;
    result.code = "not_found";
    result.message = "node.exe not found";
    return result;
  }
  result.status = ElevationStatus::kFailed;
  result.code = "failed";
  result.message = "firewall helper exited with code " + std::to_string(exit_code);
  return result;
}

}  // namespace firewall
