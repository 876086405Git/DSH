#ifndef RUNNER_RENDER_CONFIG_H_
#define RUNNER_RENDER_CONFIG_H_

#include <windows.h>

#include <string>
#include <vector>

namespace render_config {

inline constexpr wchar_t kAnglePlatformEnv[] = L"ANGLE_DEFAULT_PLATFORM";
inline constexpr wchar_t kSwiftShaderValue[] = L"swiftshader";
inline constexpr char kFlagSoftwareRender[] = "--software-render";
inline constexpr char kFlagHardwareRender[] = "--hardware-render";
inline constexpr char kFlagWaitPid[] = "--wait-pid";
inline constexpr char kFlagFallbackRetry[] = "--render-fallback-retry";

enum class SavedMode {
  kAuto,
  kSoftware,
};

enum class EffectiveMode {
  kHardware,
  kSoftware,
};

enum class Source {
  kDefault,
  kConfig,
  kEnv,
  kCli,
};

struct Resolution {
  SavedMode saved = SavedMode::kAuto;
  EffectiveMode effective = EffectiveMode::kHardware;
  Source source = Source::kDefault;
  std::wstring angle_platform;
  bool set_env = false;
  bool clear_env = false;
  bool is_fallback_retry = false;
  DWORD wait_pid = 0;
};

const char* SavedModeName(SavedMode mode);
const char* EffectiveModeName(EffectiveMode mode);
const char* SourceName(Source source);

// Parses "software" or "auto" (trimmed, ASCII case-insensitive). Unknown values
// fall back safely to kAuto.
SavedMode ParseSavedMode(const std::string& content);

// Parses a strict API value ("software" or "auto"). Returns false for anything else.
bool TryParseSavedModeStrict(const std::string& value, SavedMode* out);

// Pure resolution of rendering mode from CLI flags, existing
// ANGLE_DEFAULT_PLATFORM env var, and persisted preference.
// Precedence: CLI flags > explicit env var > persisted config > hardware default.
Resolution Resolve(const std::vector<std::string>& args,
                   const std::wstring& env_angle_platform,
                   SavedMode saved_mode);

// Removes runner-internal lifecycle arguments (--wait-pid <pid>,
// --render-fallback-retry) before forwarding arguments to Dart.
std::vector<std::string> FilterDartArguments(
    const std::vector<std::string>& args);

// Resolves `<appdata>\DSH Go\DSH Go\render_mode.txt` (empty if appdata is empty).
std::wstring ConfigFilePath(const std::wstring& appdata);

// Resolves `<appdata>\DSH Go\DSH Go\render_diag.log` (empty if appdata is empty).
std::wstring DiagLogPath(const std::wstring& appdata);

// Reads persisted preference from |config_path| (returns kAuto if missing/unreadable).
SavedMode ReadSavedMode(const std::wstring& config_path);

// Atomically persists |mode| to |config_path|, creating parent directories as needed.
bool WriteSavedMode(const std::wstring& config_path, SavedMode mode);

// Applies |resolution| to the current process's ANGLE_DEFAULT_PLATFORM env var.
// Must be called before FlutterViewController / ANGLE initializes.
bool ApplyEnvironment(const Resolution& resolution);

// Waits bounded time for a previous instance to exit during controlled self-restart.
void WaitForProcessExit(DWORD pid, DWORD timeout_ms = 10000);

// Builds a properly quoted command line for controlled self-relaunch.
std::wstring BuildRelaunchCommandLine(const std::wstring& exe_path,
                                      DWORD wait_pid,
                                      bool software_fallback_retry);

// Launches a fresh instance of |exe_path| that waits for |wait_pid| to exit.
// When |clear_angle_env| is true, removes ANGLE_DEFAULT_PLATFORM from the child's
// inherited environment so the newly persisted config file takes effect cleanly.
bool RelaunchSelf(const std::wstring& exe_path,
                  DWORD wait_pid,
                  bool clear_angle_env,
                  bool software_fallback_retry);

// Collects active/present Win32 display adapter descriptions for diagnostics.
std::vector<std::string> EnumerateDisplayAdapters();

// Overwrites |diag_path| with concise startup render metadata (no PII/paths).
void WriteStartupDiag(const std::wstring& diag_path,
                      const Resolution& resolution);

// Appends one diagnostic line (e.g. "on_create=ok", "first_frame=ok").
void AppendDiagEvent(const std::wstring& diag_path, const std::string& event);

}  // namespace render_config

#endif  // RUNNER_RENDER_CONFIG_H_
