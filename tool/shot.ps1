# 截取 resmgr 主窗口保存为 PNG（视觉自检用）
param([string]$Out = 'docs/screenshots/overview.png')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class WinRect {
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int cmd);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
}
"@
$proc = Get-Process resmgr -ErrorAction Stop | Select-Object -First 1
$h = $proc.MainWindowHandle
if ($h -eq 0) { throw 'no window handle' }
[void][WinRect]::ShowWindow($h, 9)  # SW_RESTORE
[void][WinRect]::SetForegroundWindow($h)
# 临时置顶避免其他窗口遮挡截图（截完恢复）
[void][WinRect]::SetWindowPos($h, [IntPtr]-1, 0, 0, 0, 0, 0x0043)
Start-Sleep -Milliseconds 500
$r = New-Object WinRect+RECT
[void][WinRect]::GetWindowRect($h, [ref]$r)
$w = $r.Right - $r.Left
$ht = $r.Bottom - $r.Top
$bmp = New-Object System.Drawing.Bitmap $w, $ht
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($r.Left, $r.Top, 0, 0, (New-Object System.Drawing.Size $w, $ht))
$dir = Split-Path $Out -Parent
if ($dir -and !(Test-Path $dir)) { mkdir $dir | Out-Null }
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()
[void][WinRect]::SetWindowPos($h, [IntPtr]-2, 0, 0, 0, 0, 0x0043)  # HWND_NOTOPMOST
Write-Output "saved $Out ($w x $ht)"
