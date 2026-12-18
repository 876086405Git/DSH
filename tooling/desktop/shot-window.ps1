# Saves a PNG of one window, by its handle (PrintWindow), never the whole screen.
# Usage: shot-window.ps1 -ProcessId <pid> -Out <file.png>
param([Parameter(Mandatory)][int]$ProcessId, [Parameter(Mandatory)][string]$Out)
$ErrorActionPreference = 'Stop'
if ($ProcessId -le 0) { throw "invalid pid $ProcessId" }
Add-Type -AssemblyName System.Drawing
if (-not ('DshWindowShot' -as [type])) {
  Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public class DshWindowShot {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc p, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", SetLastError = true)] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll", SetLastError = true)] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  public static IntPtr Find(uint pid) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((h, l) => {
      uint p; GetWindowThreadProcessId(h, out p);
      var cls = new StringBuilder(64); GetClassName(h, cls, 64);
      if (p == pid && IsWindowVisible(h) && cls.ToString() == "FLUTTER_RUNNER_WIN32_WINDOW") { found = h; return false; }
      return true;
    }, IntPtr.Zero);
    return found;
  }
  public static bool TryGetRect(IntPtr h, out RECT r, out int win32Error) {
    if (GetWindowRect(h, out r)) { win32Error = 0; return true; }
    win32Error = Marshal.GetLastWin32Error();
    return false;
  }
  public static bool TryCapture(IntPtr h, IntPtr dc, out int win32Error) {
    // 2 = PW_RENDERFULLCONTENT: captures GPU-drawn content too; fall back to flags 0 if unsupported.
    if (PrintWindow(h, dc, 2) || PrintWindow(h, dc, 0)) { win32Error = 0; return true; }
    win32Error = Marshal.GetLastWin32Error();
    return false;
  }
}
'@
}
# Without this a scaled display reports the window smaller than it is and the shot is cropped.
[DshWindowShot]::SetProcessDPIAware() | Out-Null
$h = [DshWindowShot]::Find([uint32]$ProcessId)
if ($h -eq [IntPtr]::Zero) { throw "no visible runner window for pid $ProcessId" }
$r = New-Object DshWindowShot+RECT
$win32Err = 0
if (-not [DshWindowShot]::TryGetRect($h, [ref]$r, [ref]$win32Err)) {
  throw "GetWindowRect failed for pid $ProcessId (win32=$win32Err)"
}
$w = $r.R - $r.L; $ht = $r.B - $r.T
if ($w -le 0 -or $ht -le 0) {
  throw "window for pid $ProcessId has non-positive size ($w x $ht)"
}
$bmp = New-Object System.Drawing.Bitmap $w, $ht
try {
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  try {
    $dc = $g.GetHdc()
    try {
      if (-not [DshWindowShot]::TryCapture($h, $dc, [ref]$win32Err)) {
        throw "PrintWindow failed for pid $ProcessId (win32=$win32Err)"
      }
    } finally {
      $g.ReleaseHdc($dc)
    }
  } finally {
    $g.Dispose()
  }
  $bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
} finally {
  $bmp.Dispose()
}
"$w x $ht -> $Out"
