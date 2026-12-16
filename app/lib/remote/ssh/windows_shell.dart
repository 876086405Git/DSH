import 'dart:convert';
import 'dart:typed_data';

/// Win32-OpenSSH announces `SSH-2.0-OpenSSH_for_Windows_<version>` and hands
/// an exec command to cmd.exe (or its configured DefaultShell) through a
/// rebuilt Windows command line: a newline ends the command and backslashes
/// are lost on the way (#3682), so no shell script survives as an argument.
/// Cygwin and MSYS2 sshd report plain OpenSSH and run commands with a POSIX
/// shell, so they keep the `sh -lc` path.
bool isWindowsSshServer(String? banner) =>
    banner != null && banner.contains(RegExp('OpenSSH_for_Windows', caseSensitive: false));

/// Starts Git Bash with the script read from stdin. Every token is a plain word
/// to cmd, PowerShell and bash alike, so whichever DefaultShell parses it
/// passes it on unchanged.
final String windowsGitBashCommand =
    'powershell -NoProfile -NonInteractive -EncodedCommand ${base64.encode(_utf16le(_gitBashLauncher))}';

/// [script] as the stdin of [windowsGitBashCommand]. Base64 is plain ASCII in
/// every console code page PowerShell may read it with, and bash decodes it
/// back to the exact bytes. The variable that carried it is not passed on to
/// the managed `dsh web`.
Uint8List windowsGitBashInput(String script) =>
    ascii.encode('${base64.encode(utf8.encode('unset DSHAPP_SCRIPT\n$script\n'))}\n');

/// Writes the bytes of [windowsReceiveInput] to [folder]/[name] in the user's profile: a script
/// argument or an environment variable would be too short for a file.
String windowsReceiveCommand(String folder, String name) {
  final script = '''
\$ProgressPreference = 'SilentlyContinue'
try {
  \$dir = [IO.Directory]::CreateDirectory([IO.Path]::Combine(\$env:USERPROFILE, '$folder')).FullName
  [IO.File]::WriteAllBytes([IO.Path]::Combine(\$dir, '$name'), [Convert]::FromBase64String((@(\$input) -join '')))
} catch { [Console]::Error.WriteLine(\$_); exit 1 }
''';
  return 'powershell -NoProfile -NonInteractive -EncodedCommand ${base64.encode(_utf16le(script))}';
}

Uint8List windowsReceiveInput(Uint8List bytes) => ascii.encode('${base64.encode(bytes)}\n');

Uint8List _utf16le(String text) {
  final bytes = Uint8List(text.length * 2);
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    bytes[i * 2] = unit & 0xff;
    bytes[i * 2 + 1] = unit >> 8;
  }
  return bytes;
}

// Windows PowerShell 5.1 ships with every Windows 10/11 host. It finds Git
// Bash where Git for Windows installs it (or an MSYS2/Cygwin bash on PATH,
// never the WSL launcher in System32 or WindowsApps) and hands it the still
// encoded script in an environment variable: a redirected stdin would start
// with a BOM whenever the console code page is UTF-8, and an argument would
// meet the command-line parsing this avoids. Only .NET calls, since an
// autoloaded cmdlet can print progress records onto the SSH output. bash
// inherits stdout/stderr, so its bytes and the bootstrap frames reach the
// phone unchanged.
const _gitBashLauncher = r'''
$ProgressPreference = 'SilentlyContinue'
try {
  $script = (@($input) -join '').Trim()
  $path = @($env:PATH -split ';' | ForEach-Object { $_.Trim().Trim('"').TrimEnd('\') } | Where-Object { $_ })
  $roots = @(
    [Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SOFTWARE\GitForWindows', 'InstallPath', $null)
    [Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\SOFTWARE\GitForWindows', 'InstallPath', $null)
  )
  foreach ($dir in $path) {
    if ([IO.File]::Exists("$dir\git.exe")) {
      $up = [IO.Path]::GetDirectoryName($dir)
      $roots += $up, [IO.Path]::GetDirectoryName($up)
    }
  }
  $roots += "$env:ProgramFiles\Git", "${env:ProgramFiles(x86)}\Git", "$env:LOCALAPPDATA\Programs\Git"
  $candidates = @(foreach ($root in $roots) { if ($root) { "$root\bin\bash.exe"; "$root\usr\bin\bash.exe" } })
  $candidates += @(foreach ($dir in $path) { if ($dir -notmatch '\\(System32|SysWOW64|Sysnative|WindowsApps)$') { "$dir\bash.exe" } })
  $bash = $null
  foreach ($candidate in $candidates) { if ([IO.File]::Exists($candidate)) { $bash = $candidate; break } }
  if (-not $bash) {
    [Console]::Error.WriteLine('DSH Go found no Git Bash on this Windows host. Install Git for Windows: https://git-scm.com/download/win')
    exit 127
  }
  $start = New-Object Diagnostics.ProcessStartInfo $bash, '-l -c "source <(printenv DSHAPP_SCRIPT | base64 -d)"'
  $start.UseShellExecute = $false
  $start.EnvironmentVariables['DSHAPP_SCRIPT'] = $script
  $child = [Diagnostics.Process]::Start($start)
  $child.WaitForExit()
  exit $child.ExitCode
} catch {
  [Console]::Error.WriteLine("DSH Go could not start Git Bash: $_")
  exit 1
}
''';
