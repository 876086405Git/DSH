// Standalone unit test for Windows ANGLE rendering mode resolution,
// persistence, environment application, and relaunch command line quoting.
//
// Compile & run (x64 Native Tools / vcvars64.bat):
//   cl /std:c++17 /W4 /WX /wd4100 /EHsc /utf-8 /DUNICODE /D_UNICODE /DNOMINMAX
//      /D_HAS_EXCEPTIONS=0 firewall_elevation.cpp render_config.cpp
//      render_config_test.cpp shell32.lib ole32.lib user32.lib
//      /Fe:render_config_test.exe
//   .\render_config_test.exe

#include "render_config.h"

#include <shellapi.h>

#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <string>
#include <vector>

namespace {

int g_failures = 0;

void Check(bool cond, const char* expr, int line) {
  if (!cond) {
    std::fprintf(stderr, "FAIL line %d: %s\n", line, expr);
    ++g_failures;
  }
}

#define CHECK(expr) Check((expr), #expr, __LINE__)

std::vector<std::wstring> ParseCommandLine(const std::wstring& cmdline) {
  int argc = 0;
  wchar_t** argv = ::CommandLineToArgvW(cmdline.c_str(), &argc);
  std::vector<std::wstring> args;
  if (argv != nullptr) {
    for (int i = 0; i < argc; ++i) {
      args.emplace_back(argv[i]);
    }
    ::LocalFree(argv);
  }
  return args;
}

std::wstring ReadEnv(const wchar_t* name, bool* present) {
  DWORD required = ::GetEnvironmentVariableW(name, nullptr, 0);
  if (required == 0) {
    *present = (::GetLastError() != ERROR_ENVVAR_NOT_FOUND);
    return std::wstring();
  }
  *present = true;
  std::wstring value(required, L'\0');
  DWORD written = ::GetEnvironmentVariableW(name, value.data(), required);
  if (written == 0 || written >= required) {
    return std::wstring();
  }
  value.resize(written);
  return value;
}

void TestPrecedenceAndResolution() {
  // 1. Default: healthy GPUs stay on hardware ANGLE D3D11 with no env mutation.
  {
    auto r = render_config::Resolve({}, L"", render_config::SavedMode::kAuto);
    CHECK(r.effective == render_config::EffectiveMode::kHardware);
    CHECK(r.source == render_config::Source::kDefault);
    CHECK(!r.set_env);
    CHECK(!r.clear_env);
    CHECK(r.angle_platform.empty());
  }

  // 2. Persisted software mode sets ANGLE_DEFAULT_PLATFORM=swiftshader.
  {
    auto r =
        render_config::Resolve({}, L"", render_config::SavedMode::kSoftware);
    CHECK(r.effective == render_config::EffectiveMode::kSoftware);
    CHECK(r.source == render_config::Source::kConfig);
    CHECK(r.set_env);
    CHECK(!r.clear_env);
    CHECK(r.angle_platform == L"swiftshader");
  }

  // 3. Explicit env var overrides persisted config and is preserved untouched.
  {
    auto r = render_config::Resolve({}, L"d3d11",
                                    render_config::SavedMode::kSoftware);
    CHECK(r.effective == render_config::EffectiveMode::kHardware);
    CHECK(r.source == render_config::Source::kEnv);
    CHECK(!r.set_env);
    CHECK(!r.clear_env);
    CHECK(r.angle_platform == L"d3d11");
  }
  {
    auto r = render_config::Resolve({}, L" SwiftShader \r\n",
                                    render_config::SavedMode::kAuto);
    CHECK(r.effective == render_config::EffectiveMode::kSoftware);
    CHECK(r.source == render_config::Source::kEnv);
    CHECK(!r.set_env);
    CHECK(!r.clear_env);
    CHECK(r.angle_platform == L"SwiftShader");
  }

  // 4. CLI flags beat both env var and persisted config; last CLI flag wins.
  {
    auto r = render_config::Resolve({"--software-render"}, L"d3d11",
                                    render_config::SavedMode::kAuto);
    CHECK(r.effective == render_config::EffectiveMode::kSoftware);
    CHECK(r.source == render_config::Source::kCli);
    CHECK(r.set_env);
    CHECK(!r.clear_env);
    CHECK(r.angle_platform == L"swiftshader");
  }
  {
    auto r = render_config::Resolve(
        {"--software-render", "--hardware-render"}, L"swiftshader",
        render_config::SavedMode::kSoftware);
    CHECK(r.effective == render_config::EffectiveMode::kHardware);
    CHECK(r.source == render_config::Source::kCli);
    CHECK(!r.set_env);
    CHECK(r.clear_env);
    CHECK(r.angle_platform.empty());
  }

  // 5. Internal restart flags parse cleanly and are stripped from Dart args.
  {
    std::vector<std::string> args = {
        "--software-render", "--render-fallback-retry", "--wait-pid", "4242",
        "--custom-arg"};
    auto r =
        render_config::Resolve(args, L"", render_config::SavedMode::kAuto);
    CHECK(r.is_fallback_retry);
    CHECK(r.wait_pid == 4242);

    auto dart_args = render_config::FilterDartArguments(args);
    CHECK(dart_args.size() == 2);
    if (dart_args.size() == 2) {
      CHECK(dart_args[0] == "--software-render");
      CHECK(dart_args[1] == "--custom-arg");
    }
  }
}

void TestParsingAndPersistence() {
  CHECK(render_config::ParseSavedMode("software\n") ==
        render_config::SavedMode::kSoftware);
  CHECK(render_config::ParseSavedMode("  SOFTWARE \r\n") ==
        render_config::SavedMode::kSoftware);
  CHECK(render_config::ParseSavedMode("auto") ==
        render_config::SavedMode::kAuto);
  CHECK(render_config::ParseSavedMode("garbage") ==
        render_config::SavedMode::kAuto);

  render_config::SavedMode strict_mode = render_config::SavedMode::kAuto;
  CHECK(render_config::TryParseSavedModeStrict("software", &strict_mode) &&
        strict_mode == render_config::SavedMode::kSoftware);
  CHECK(render_config::TryParseSavedModeStrict("auto", &strict_mode) &&
        strict_mode == render_config::SavedMode::kAuto);
  CHECK(!render_config::TryParseSavedModeStrict("d3d11", &strict_mode));
  CHECK(!render_config::TryParseSavedModeStrict("", &strict_mode));

  wchar_t temp_root[MAX_PATH] = L"";
  DWORD len = ::GetTempPathW(MAX_PATH, temp_root);
  CHECK(len > 0 && len < MAX_PATH);
  std::wstring profile_root =
      std::wstring(temp_root) + L"dsh-render-test-" +
      std::to_wstring(::GetCurrentProcessId());
  std::wstring cfg = render_config::ConfigFilePath(profile_root);
  std::wstring diag = render_config::DiagLogPath(profile_root);

  CHECK(render_config::ReadSavedMode(cfg) == render_config::SavedMode::kAuto);
  CHECK(render_config::WriteSavedMode(cfg, render_config::SavedMode::kSoftware));
  CHECK(render_config::ReadSavedMode(cfg) ==
        render_config::SavedMode::kSoftware);
  CHECK(render_config::WriteSavedMode(cfg, render_config::SavedMode::kAuto));
  CHECK(render_config::ReadSavedMode(cfg) == render_config::SavedMode::kAuto);

  auto res =
      render_config::Resolve({}, L"", render_config::SavedMode::kSoftware);
  render_config::WriteStartupDiag(diag, res);
  render_config::AppendDiagEvent(diag, "first_frame=ok");
  {
    std::ifstream in(diag.c_str());
    std::string body((std::istreambuf_iterator<char>(in)),
                     std::istreambuf_iterator<char>());
    CHECK(body.find("effective_mode=software") != std::string::npos);
    CHECK(body.find("source=config") != std::string::npos);
    CHECK(body.find("angle_platform=swiftshader") != std::string::npos);
    CHECK(body.find("event=first_frame=ok") != std::string::npos);
  }

  ::DeleteFileW(cfg.c_str());
  ::DeleteFileW(diag.c_str());
  ::RemoveDirectoryW((profile_root + L"\\DSH Go\\DSH Go").c_str());
  ::RemoveDirectoryW((profile_root + L"\\DSH Go").c_str());
  ::RemoveDirectoryW(profile_root.c_str());
}

void TestApplyEnvironmentAndRelaunchCommandLine() {
  bool had_orig = false;
  std::wstring orig = ReadEnv(render_config::kAnglePlatformEnv, &had_orig);

  ::SetEnvironmentVariableW(render_config::kAnglePlatformEnv, nullptr);
  auto sw = render_config::Resolve({}, L"", render_config::SavedMode::kSoftware);
  CHECK(render_config::ApplyEnvironment(sw));
  bool present = false;
  CHECK(ReadEnv(render_config::kAnglePlatformEnv, &present) == L"swiftshader" &&
        present);

  auto hw = render_config::Resolve({"--hardware-render"}, L"swiftshader",
                                   render_config::SavedMode::kSoftware);
  CHECK(render_config::ApplyEnvironment(hw));
  ReadEnv(render_config::kAnglePlatformEnv, &present);
  CHECK(!present);

  // Restore original environment.
  ::SetEnvironmentVariableW(render_config::kAnglePlatformEnv,
                            had_orig ? orig.c_str() : nullptr);

  // Relaunch command lines round-trip through CommandLineToArgvW.
  const std::wstring exe = L"C:\\Program Files\\DSH Go\\dsh_go.exe";
  {
    auto argv =
        ParseCommandLine(render_config::BuildRelaunchCommandLine(exe, 1234, false));
    CHECK(argv.size() == 3);
    if (argv.size() == 3) {
      CHECK(argv[0] == exe);
      CHECK(argv[1] == L"--wait-pid");
      CHECK(argv[2] == L"1234");
    }
  }
  {
    auto argv =
        ParseCommandLine(render_config::BuildRelaunchCommandLine(exe, 5678, true));
    CHECK(argv.size() == 5);
    if (argv.size() == 5) {
      CHECK(argv[0] == exe);
      CHECK(argv[1] == L"--software-render");
      CHECK(argv[2] == L"--render-fallback-retry");
      CHECK(argv[3] == L"--wait-pid");
      CHECK(argv[4] == L"5678");
    }
  }
}

}  // namespace

int main() {
  TestPrecedenceAndResolution();
  TestParsingAndPersistence();
  TestApplyEnvironmentAndRelaunchCommandLine();

  if (g_failures > 0) {
    std::fprintf(stderr, "FAILED: %d assertions\n", g_failures);
    return EXIT_FAILURE;
  }
  std::printf("PASS: render_config_test\n");
  return EXIT_SUCCESS;
}
