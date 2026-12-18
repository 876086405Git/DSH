# Builds the Windows desktop app into a portable zip and (when Inno Setup 6 is available)
# a one-click installer:
#   tooling/build-desktop.ps1 [-Out dist] [-Entry <dart file>] [-BuildName <x.y.z>] [-BuildNumber <code>] [-DryRun] [-NoInstaller] [-NoZip] [-Iscc <path>]
# -Entry builds another entry point (app/integration_test/desktop_real.dart, for tooling/desktop/run-real.ps1 -Exe) and
# names the zip with -entry; the shipped build is without -Entry.
# Each build passes --build-name, --build-number, and --dart-define=DSH_APP_VERSION=<name>+<code> (UTC+8 build minute
# from the same sequence as tooling/build_number.py unless -BuildNumber or a non-placeholder pubspec +N is set) so
# AppInfo.version matches the build and LocalHost upgrades ~/.dsh-go/host automatically.
# Both outputs package the release folder plus data/node/node.exe (Node 22 LTS, win-x64, the host's runtime).
param(
  [string]$Out = (Join-Path $PSScriptRoot '../dist'),
  [string]$Entry = '',
  [string]$BuildName = '',
  [string]$BuildNumber = '',
  [string]$Flutter = $(if ($env:FLUTTER_BIN) { $env:FLUTTER_BIN } else { 'flutter' }),
  [string]$Iscc = $(if ($env:ISCC_BIN) { $env:ISCC_BIN } else { '' }),
  [switch]$DryRun,
  [switch]$NoInstaller,
  [switch]$NoZip
)
$ErrorActionPreference = 'Stop'

# nodejs.org/dist/v22.24.0/SHASUMS256.txt
$NodeVersion = '22.24.0'
$NodeZipSha256 = '4263b6f719b291ceec663d4416100e745429f3981e76eb97d362409e635e3366'

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$app = Join-Path $repo 'app'
$release = Join-Path $app 'build/windows/x64/runner/Release'

$pubspecMatch = Select-String -Path (Join-Path $app 'pubspec.yaml') -Pattern '^version:\s*([^\s+]+)(?:\+(\d+))?' | Select-Object -First 1
if (-not $pubspecMatch) { throw 'version not found in app/pubspec.yaml' }
$version = if ($BuildName) { $BuildName } else { $pubspecMatch.Matches[0].Groups[1].Value }
if ($version -notmatch '^\d+\.\d+\.\d+(-[0-9A-Za-z.]+)?$') {
  throw "build name must be X.Y.Z or X.Y.Z-pre: $version"
}
if ($BuildNumber) {
  if ($BuildNumber -notmatch '^\d+$') { throw "build number is a positive integer: $BuildNumber" }
  $code = [int64]$BuildNumber
  if ($code -eq 1) { throw 'build number 1 is reserved for the pubspec placeholder; omit -BuildNumber for automatic numbering' }
  if ($code -lt 1 -or $code -gt 2100000000) { throw "build number must be 2..2100000000: $BuildNumber" }
} else {
  $pubspecBuildText = $pubspecMatch.Matches[0].Groups[2].Value
  $pubspecCode = if ($pubspecBuildText) { [int64]$pubspecBuildText } else { 0 }
  if ($pubspecCode -gt 1) {
    if ($pubspecCode -gt 2100000000) { throw "pubspec build number exceeds 2100000000: $pubspecCode" }
    $code = $pubspecCode
  } else {
    $utc8 = [DateTimeOffset]::UtcNow.ToOffset([TimeSpan]::FromHours(8))
    if ($utc8.Year -lt 2026) { throw "build clock is before 2026: $utc8" }
    $code = ([int64]($utc8.Year - 2026) * 100000000) + ($utc8.Month * 1000000) + ($utc8.Day * 10000) + ($utc8.Hour * 100) + $utc8.Minute
    if ($code -gt 2100000000) { throw "build number exceeds 2100000000: $code" }
  }
}
$appVersion = "$version+$code"
$entryArgs = if ($Entry) { @('-t', $Entry) } else { @() }
$buildArgs = @(
  'build', 'windows', '--release', '--no-pub',
  '--build-name', $version,
  '--build-number', "$code",
  "--dart-define=DSH_APP_VERSION=$appVersion"
) + $entryArgs

if ($DryRun) {
  "$Flutter $($buildArgs -join ' ')"
  return
}

# Clean previous Release output so stale binaries, assets or cross-Entry leftovers never leak into the build.
if (Test-Path -LiteralPath $release) {
  Remove-Item -LiteralPath $release -Recurse -Force
}

Push-Location $app
try {
  & (Join-Path $PSScriptRoot 'desktop/prepare-plugins.ps1') -Flutter $Flutter -App $app
  & $Flutter @buildArgs
  if ($LASTEXITCODE -ne 0) { throw 'flutter build windows failed' }
} finally { Pop-Location }

$cache = Join-Path $repo 'tooling/.node-cache'
$zip = Join-Path $cache "node-v$NodeVersion-win-x64.zip"
New-Item -ItemType Directory -Force $cache | Out-Null
if (-not (Test-Path -LiteralPath $zip)) {
  Invoke-WebRequest "https://nodejs.org/dist/v$NodeVersion/node-v$NodeVersion-win-x64.zip" -OutFile $zip
}
$actual = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLower()
if ($actual -ne $NodeZipSha256) {
  Remove-Item -LiteralPath $zip -Force
  throw "Node zip hash $actual is not the pinned $NodeZipSha256"
}

$tmp = Join-Path $cache 'extract'
$stage = Join-Path $cache 'stage'
$art = Join-Path $cache 'installer-art'
try {
  foreach ($dir in $tmp, $stage, $art) {
    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
  }
  New-Item -ItemType Directory -Force $stage | Out-Null
  Copy-Item -Path (Join-Path $release '*') -Destination $stage -Recurse -Force

  Expand-Archive -LiteralPath $zip -DestinationPath $tmp -Force
  $nodeDir = Join-Path $stage 'data/node'
  New-Item -ItemType Directory -Force $nodeDir | Out-Null
  Copy-Item -LiteralPath (Join-Path $tmp "node-v$NodeVersion-win-x64/node.exe") -Destination (Join-Path $nodeDir 'node.exe') -Force

  $forbidden = @(
    'native_assets.json',
    'data/flutter_assets/kernel_blob.bin',
    'data/flutter_assets/isolate_snapshot_data',
    'data/flutter_assets/vm_snapshot_data'
  )
  foreach ($rel in $forbidden) {
    if (Test-Path -LiteralPath (Join-Path $stage $rel)) {
      throw "unexpected non-release file in staged bundle: $rel"
    }
  }

  $required = @(
    'dsh_go.exe',
    'flutter_windows.dll',
    'sqlite3.dll',
    'msvcp140.dll',
    'vcruntime140.dll',
    'vcruntime140_1.dll',
    'data/app.so',
    'data/icudtl.dat',
    'data/node/node.exe',
    'data/flutter_assets/NativeAssetsManifest.json',
    'data/flutter_assets/desktop/app_icon.ico'
  )
  foreach ($rel in $required) {
    if (-not (Test-Path -LiteralPath (Join-Path $stage $rel))) {
      throw "missing required file in staged bundle: $rel"
    }
  }

  New-Item -ItemType Directory -Force $Out | Out-Null
  $outAbs = (Resolve-Path $Out).Path
  "version $appVersion"

  if (-not $NoZip) {
    $target = Join-Path $outAbs "dsh-go-windows-x64-$version$(if ($Entry) { '-entry' }).zip"
    if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Force }
    Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $target
    "built $target"
  }

  if (-not $NoInstaller -and -not $Entry) {
    $isccExe = $Iscc
    if (-not $isccExe) {
      $cmd = Get-Command iscc.exe -ErrorAction SilentlyContinue
      if ($cmd) { $isccExe = $cmd.Source }
    }
    if (-not $isccExe) {
      $candidates = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'),
        (Join-Path $env:ProgramFiles 'Inno Setup 6\ISCC.exe')
      )
      foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c)) { $isccExe = $c; break }
      }
    }
    if ($isccExe) {
      $python = Get-Command python3 -ErrorAction SilentlyContinue
      if (-not $python) { $python = Get-Command python -ErrorAction SilentlyContinue }
      if (-not $python) { throw 'python3/python is required to generate Inno Setup artwork' }
      & $python.Source (Join-Path $PSScriptRoot 'desktop/make-installer-art.py') --out $art
      if ($LASTEXITCODE -ne 0) { throw 'make-installer-art.py failed' }

      $iss = Join-Path $PSScriptRoot 'desktop/installer.iss'
      $setupBase = "dsh-go-windows-x64-$version-setup"
      & $isccExe `
        "/DAppVersion=$version" `
        "/DStageDir=$stage" `
        "/DArtDir=$art" `
        "/DOutputDir=$outAbs" `
        "/DOutputBaseFilename=$setupBase" `
        $iss
      if ($LASTEXITCODE -ne 0) { throw 'ISCC.exe failed to build installer' }
      "built $(Join-Path $outAbs "$setupBase.exe")"
    } else {
      Write-Warning 'Inno Setup 6 (ISCC.exe) not found; skipped building -setup.exe (portable zip is ready).'
    }
  }
} finally {
  foreach ($dir in $tmp, $stage, $art) {
    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
  }
}
