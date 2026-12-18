# Builds the Windows desktop app and zips it: tooling/build-desktop.ps1 [-Out dist] [-Entry <dart file>]
# -Entry builds another entry point (app/integration_test/desktop_real.dart, for tooling/desktop/run-real.ps1 -Exe) and
# names the zip with -entry; the shipped zip is the build without it.
# The zip holds a clean staging of the release folder plus data/node/node.exe (Node 22 LTS, win-x64, the host's runtime).
# An installer comes later.
param(
  [string]$Out = (Join-Path $PSScriptRoot '../dist'),
  [string]$Entry = '',
  [string]$Flutter = $(if ($env:FLUTTER_BIN) { $env:FLUTTER_BIN } else { 'flutter' })
)
$ErrorActionPreference = 'Stop'

# nodejs.org/dist/v22.24.0/SHASUMS256.txt
$NodeVersion = '22.24.0'
$NodeZipSha256 = '4263b6f719b291ceec663d4416100e745429f3981e76eb97d362409e635e3366'

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$app = Join-Path $repo 'app'
$release = Join-Path $app 'build/windows/x64/runner/Release'

# Clean previous Release output so stale binaries, assets or cross-Entry leftovers never leak into the build.
if (Test-Path -LiteralPath $release) {
  Remove-Item -LiteralPath $release -Recurse -Force
}

Push-Location $app
try {
  # pub get ends non-zero when it cannot create symlinks; the junctions below stand in for them.
  & $Flutter pub get
  & (Join-Path $PSScriptRoot 'desktop/link-plugins.ps1') -App $app
  $entryArgs = if ($Entry) { @('-t', $Entry) } else { @() }
  & $Flutter build windows --release --no-pub @entryArgs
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
try {
  foreach ($dir in $tmp, $stage) {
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

  $version = (Select-String -Path (Join-Path $app 'pubspec.yaml') -Pattern '^version:\s*([\d.]+)').Matches[0].Groups[1].Value
  New-Item -ItemType Directory -Force $Out | Out-Null
  $target = Join-Path (Resolve-Path $Out).Path "dsh-go-windows-x64-$version$(if ($Entry) { '-entry' }).zip"
  if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Force }
  Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $target
  "built $target"
} finally {
  foreach ($dir in $tmp, $stage) {
    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
  }
}
