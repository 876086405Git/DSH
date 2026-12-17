# Flutter links each Windows plugin into windows/flutter/ephemeral/.plugin_symlinks with symbolic
# links, which need Developer Mode or an elevated shell. Directory junctions do the same job
# for the CMake build without either, so create or refresh them here (after `flutter pub get`).
param([string]$App = (Join-Path $PSScriptRoot '../../app'))
$ErrorActionPreference = 'Stop'
$App = (Resolve-Path $App).Path
$list = Get-Content -LiteralPath (Join-Path $App '.flutter-plugins-dependencies') -Raw | ConvertFrom-Json
$dir = Join-Path $App 'windows/flutter/ephemeral/.plugin_symlinks'
New-Item -ItemType Directory -Force $dir | Out-Null

foreach ($plugin in @($list.plugins.windows)) {
  if ($null -eq $plugin) { continue }
  $link = Join-Path $dir $plugin.name
  $expected = [System.IO.Path]::GetFullPath($plugin.path).TrimEnd('\', '/')
  if (-not (Test-Path -LiteralPath $expected -PathType Container)) {
    throw "plugin target missing for $($plugin.name): $expected"
  }
  $item = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue
  if ($null -ne $item) {
    $isReparse = [bool]($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)
    $rawTarget = $item.Target | Select-Object -First 1
    $actual = $null
    if ($rawTarget) {
      $cleanTarget = $rawTarget -replace '^(\\\\\?\\|\\\?\?\\)', ''
      if (-not [System.IO.Path]::IsPathRooted($cleanTarget)) {
        $cleanTarget = Join-Path $dir $cleanTarget
      }
      $actual = [System.IO.Path]::GetFullPath($cleanTarget).TrimEnd('\', '/')
    }
    if ($isReparse -and $actual -and ($actual -ieq $expected) -and (Test-Path -LiteralPath $actual -PathType Container)) {
      continue
    }
    if (-not $isReparse) {
      throw "refusing to replace non-link at $link"
    }
    if ($item.PSIsContainer) {
      [System.IO.Directory]::Delete($link)
    } else {
      [System.IO.File]::Delete($link)
    }
  }
  New-Item -ItemType Junction -Path $link -Target $expected | Out-Null
  "linked $($plugin.name)"
}
