# Builds app/windows/runner/resources/app_icon.ico from the iOS icon master: the square is
# rounded the way Windows shows app icons, and every size is a PNG frame.
param(
  [string]$Source = (Join-Path $PSScriptRoot '../../app/ios/Runner/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png'),
  [string]$Out = (Join-Path $PSScriptRoot '../../app/windows/runner/resources/app_icon.ico')
)
Add-Type -AssemblyName System.Drawing
$master = [System.Drawing.Image]::FromFile((Resolve-Path $Source))
$sizes = 16, 24, 32, 48, 64, 128, 256
$frames = foreach ($s in $sizes) {
  $bmp = New-Object System.Drawing.Bitmap $s, $s, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'
  $g.InterpolationMode = 'HighQualityBicubic'
  $g.PixelOffsetMode = 'HighQuality'
  $r = $s * 0.22
  $path = New-Object System.Drawing.Drawing2D.GraphicsPath
  $path.AddArc(0, 0, 2 * $r, 2 * $r, 180, 90)
  $path.AddArc($s - 2 * $r, 0, 2 * $r, 2 * $r, 270, 90)
  $path.AddArc($s - 2 * $r, $s - 2 * $r, 2 * $r, 2 * $r, 0, 90)
  $path.AddArc(0, $s - 2 * $r, 2 * $r, 2 * $r, 90, 90)
  $path.CloseFigure()
  $g.SetClip($path)
  $g.DrawImage($master, 0, 0, $s, $s)
  $g.Dispose()
  $ms = New-Object System.IO.MemoryStream
  $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
  $bmp.Dispose()
  , @($s, $ms.ToArray())
}
$master.Dispose()
$stream = [System.IO.File]::Create($Out)
$w = New-Object System.IO.BinaryWriter $stream
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$frames.Count)
$offset = 6 + 16 * $frames.Count
foreach ($f in $frames) {
  $s = $f[0]; $bytes = $f[1]
  $w.Write([byte]($s % 256)); $w.Write([byte]($s % 256)); $w.Write([byte]0); $w.Write([byte]0)
  $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$bytes.Length); $w.Write([uint32]$offset)
  $offset += $bytes.Length
}
foreach ($f in $frames) { $w.Write([byte[]]$f[1]) }
$w.Dispose()
