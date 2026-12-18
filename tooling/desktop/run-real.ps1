# Walks the real desktop app from the inside (app/integration_test/desktop_real.dart) in a throwaway
# profile: tooling/desktop/run-real.ps1 [-Out <folder>] [-Exe <path to a built app>] [-Build]
# Nothing is sent through the operating system: no clicks, no keys, no UI Automation. The profile
# (USERPROFILE, APPDATA, LOCALAPPDATA) is new, the PATH is yours, so installed agents are found and
# signed in nowhere. Gateways listen on 127.0.0.1 only, so the firewall is never asked.
# With -Exe the entry is a release folder (build-desktop.ps1 -Entry integration_test/desktop_real.dart, unzipped);
# -WithoutNodeOnPath takes node off the PATH so that only the one in the folder can start the host.
param(
  [string]$Out = (Join-Path $PSScriptRoot '../../dist/real'),
  [string]$Exe,
  [switch]$Build,
  [switch]$WithoutNodeOnPath,
  [string]$Flutter = $(if ($env:FLUTTER_BIN) { $env:FLUTTER_BIN } else { 'flutter' })
)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$app = Join-Path $repo 'app'
New-Item -ItemType Directory -Force $Out | Out-Null
$Out = (Resolve-Path $Out).Path

if (-not $Exe) {
  if ($Build -or -not (Test-Path -LiteralPath (Join-Path $app 'build/windows/x64/runner/Debug/dsh_go.exe'))) {
    Push-Location $app
    try {
      & $Flutter pub get
      & (Join-Path $PSScriptRoot 'link-plugins.ps1') -App $app
      & $Flutter build windows --debug --no-pub -t integration_test/desktop_real.dart
      if ($LASTEXITCODE -ne 0) { throw 'flutter build windows failed' }
    } finally { Pop-Location }
  }
  $Exe = Join-Path $app 'build/windows/x64/runner/Debug/dsh_go.exe'
}

$nodeExe = (Get-Command node).Source
$envNames = @(
  'PATH', 'USERPROFILE', 'HOME', 'APPDATA', 'LOCALAPPDATA',
  'DSH_GO_GATEWAY_HOST', 'DSH_REAL_OUT', 'DSH_REAL_REPO', 'DSH_REAL_SPARE'
)
$savedEnv = @{}
foreach ($name in $envNames) {
  $savedEnv[$name] = [System.Environment]::GetEnvironmentVariable($name, 'Process')
}

$profileDir = $null
$tempHome = $null
$exitCode = 0
$runStart = Get-Date
try {
  if ($WithoutNodeOnPath) {
    # Proves the Node that ships with the app is the one that starts the host.
    $env:PATH = ($env:PATH -split ';' | Where-Object { $_ -and -not (Test-Path -LiteralPath (Join-Path $_.Trim('"') 'node.exe')) }) -join ';'
  }
  $profileDir = (& $nodeExe -e "console.log(require('fs').mkdtempSync(require('path').join(require('os').tmpdir(), 'dsh-real-')))").Trim()
  if (-not $profileDir -or -not (Test-Path -LiteralPath $profileDir -PathType Container)) {
    throw 'failed to create temporary profile directory'
  }
  $tempHome = Join-Path $profileDir 'home'
  $env:DSH_REAL_OUT = $Out
  $env:DSH_REAL_REPO = $repo
  $env:DSH_REAL_SPARE = Join-Path $profileDir 'spare'
  $env:USERPROFILE = $tempHome
  $env:HOME = $tempHome
  $env:APPDATA = Join-Path $tempHome 'AppData/Roaming'
  $env:LOCALAPPDATA = Join-Path $tempHome 'AppData/Local'
  $env:DSH_GO_GATEWAY_HOST = '127.0.0.1'
  foreach ($dir in $env:USERPROFILE, $env:APPDATA, $env:LOCALAPPDATA, $env:DSH_REAL_SPARE) {
    New-Item -ItemType Directory -Force $dir | Out-Null
  }

  $process = Start-Process -FilePath $Exe -WorkingDirectory (Split-Path $Exe) -PassThru `
    -RedirectStandardError (Join-Path $Out 'app-stderr.txt') `
    -RedirectStandardOutput (Join-Path $Out 'app-stdout.txt')
  # Reading Handle before WaitForExit ensures .ExitCode is populated in Windows PowerShell 5.1.
  $null = $process.Handle
  if (-not $process.WaitForExit(600000)) {
    try { $process.Kill() } catch {}
    try { $process.WaitForExit(10000) | Out-Null } catch {}
    $exitCode = 124
    "timed out; report: $(Join-Path $Out 'real.json')"
  } else {
    $process.WaitForExit()
    $exitCode = if ($null -eq $process.ExitCode) { 1 } else { [int]$process.ExitCode }
    "exit $exitCode; report: $(Join-Path $Out 'real.json')"
  }
} finally {
  try {
    if ($tempHome) {
      # What the host and the DSH it started said, for the report; then stop processes from this temp run.
      $agents = Join-Path $tempHome '.dsh-go/agents'
      foreach ($log in 'logs/agent-host.log', 'dsh/web.log') {
        try {
          $from = Join-Path $agents $log
          if (Test-Path -LiteralPath $from) {
            Copy-Item -LiteralPath $from -Destination (Join-Path $Out ('host-' + ($log -replace '/', '-'))) -Force
          }
        } catch {}
      }

      $stoppedAny = $false
      $pidFile = Join-Path $agents 'dsh/web.pid'
      if (Test-Path -LiteralPath $pidFile) {
        try {
          $rawPid = Get-Content -LiteralPath $pidFile -Raw -ErrorAction SilentlyContinue
          $parsedPid = 0
          if ($rawPid -and [int]::TryParse($rawPid.Trim(), [ref]$parsedPid) -and $parsedPid -gt 0 -and $parsedPid -ne $PID) {
            $dshProc = Get-Process -Id $parsedPid -ErrorAction SilentlyContinue
            if ($null -ne $dshProc) {
              $startedHere = $false
              try { $startedHere = $dshProc.StartTime -ge $runStart.AddSeconds(-2) } catch {}
              if ($startedHere) {
                Stop-Process -Id $parsedPid -Force -ErrorAction SilentlyContinue
                $stoppedAny = $true
              }
            }
          }
        } catch {}
      }

      if ($profileDir) {
        try {
          $hostDir = Join-Path $tempHome '.dsh-go/host'
          if (Test-Path -LiteralPath $hostDir -PathType Container) {
            Set-Content -LiteralPath (Join-Path $hostDir 'stop') -Value '' -Encoding Ascii -ErrorAction SilentlyContinue
          }
        } catch {}
        try {
          $needle = ([System.IO.Path]::GetFullPath($profileDir).TrimEnd('\', '/') -replace '/', '\') + '\'
          $findOwnedNodes = {
            @(Get-CimInstance Win32_Process -Filter "Name = 'node.exe'" -ErrorAction SilentlyContinue | Where-Object {
              $_.ProcessId -ne $PID -and $_.CommandLine -and
              (($_.CommandLine -replace '/', '\').IndexOf($needle, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
            })
          }
          # Stop supervisor(s) (run.mjs) before workers so a supervisor cannot respawn a worker mid-cleanup.
          $supervisors = @(& $findOwnedNodes | Where-Object { $_.CommandLine -match 'run\.mjs' })
          foreach ($proc in $supervisors) {
            Stop-Process -Id $proc.ProcessId -Force -ErrorAction SilentlyContinue
            $stoppedAny = $true
          }
          if ($supervisors.Count -gt 0) { Start-Sleep -Milliseconds 200 }
          foreach ($proc in (& $findOwnedNodes)) {
            Stop-Process -Id $proc.ProcessId -Force -ErrorAction SilentlyContinue
            $stoppedAny = $true
          }
        } catch {}
      }

      if ($stoppedAny) { Start-Sleep -Seconds 2 }
    }
  } finally {
    if ($profileDir) {
      # Junctions inside would make Remove-Item walk out of the folder; Node's rmSync does not.
      try {
        & $nodeExe -e "require('fs').rmSync(process.argv[1], { recursive: true, force: true, maxRetries: 10, retryDelay: 300 })" $profileDir
      } catch {}
    }
    foreach ($name in $envNames) {
      if ($null -eq $savedEnv[$name]) {
        Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
      } else {
        [System.Environment]::SetEnvironmentVariable($name, $savedEnv[$name], 'Process')
      }
    }
  }
}

if ($exitCode -ne 0) { exit $exitCode }
