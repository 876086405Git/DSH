# Only a missing Windows symlink privilege can be replaced by junctions.
param([string]$Flutter, [string]$App)
$ErrorActionPreference = 'Stop'
# Windows PowerShell turns native stderr into ErrorRecords even with 2>&1.
try {
  $ErrorActionPreference = 'Continue'
  $output = & $Flutter pub get 2>&1
  $code = $LASTEXITCODE
} finally { $ErrorActionPreference = 'Stop' }
$lines = @($output | ForEach-Object { "$_" })
$lines | ForEach-Object { $_ }
if ($code -ne 0) {
  if (-not ($lines -match 'Building with plugins requires symlink support\.')) {
    throw "flutter pub get failed ($code)"
  }
  $config = '.dart_tool/package_config.json'
  foreach ($file in $config, '.flutter-plugins-dependencies') {
    $path = Join-Path $App $file
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
      throw "flutter pub get failed ($code): missing $file"
    }
    try {
      $json = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
      throw "invalid ${file}: $($_.Exception.Message)"
    }
    if (($file -eq $config -and ($null -eq $json -or $json.packages -isnot [array] -or $json.packages.Count -eq 0)) -or
        ($file -ne $config -and ($null -eq $json -or $null -eq $json.plugins -or $json.plugins.windows -isnot [array]))) {
      throw "invalid $file"
    }
  }
}
& (Join-Path $PSScriptRoot 'link-plugins.ps1') -App $App
