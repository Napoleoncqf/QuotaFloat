param([switch]$Refresh)
$ErrorActionPreference='Stop'
Set-Location (Split-Path $PSScriptRoot)
Add-Type -AssemblyName System.Drawing
if (-not ('FloatWindow' -as [type])) {
    Add-Type @'
using System;
using System.Runtime.InteropServices;
public class FloatWindow {
    [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(IntPtr type, string title);
    [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr win, out int pid);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr win, out System.Drawing.Rectangle rect);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr win);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr win, IntPtr dc, int flags);
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr win, int id, int wp, int lp);
}
'@
}
$oldDpi=[FloatWindow]::SetThreadDpiAwarenessContext([IntPtr](-2))
try {
$window=[FloatWindow]::FindWindow([IntPtr]::Zero,'额度悬浮窗')
$owner=0
[void][FloatWindow]::GetWindowThreadProcessId($window,[ref]$owner)
if ($window -eq 0 -or (Get-Process -Id $owner).Path -ne (Resolve-Path bin/QuotaFloat.exe).Path) {throw 'Widget not found'}
if (![FloatWindow]::IsWindowVisible($window)) {throw 'Widget hidden'}
function Save-PanelImage([string]$name) {
    $rect=New-Object Drawing.Rectangle
    [void][FloatWindow]::GetWindowRect($window,[ref]$rect)
    $w=$rect.Width-$rect.X
    $h=$rect.Height-$rect.Y
    Write-Host "$name @ $($rect.X),$($rect.Y) $w x $h"
    $image=New-Object Drawing.Bitmap($w,$h)
    $graphics=[Drawing.Graphics]::FromImage($image)
    $dc=$graphics.GetHdc()
    try {
        if (![FloatWindow]::PrintWindow($window,$dc,2)) { throw 'PrintWindow failed' }
    } finally { $graphics.ReleaseHdc($dc); $graphics.Dispose() }
    $image.Save((Join-Path $PWD ".agent/work/QF01/$name.png"),[Drawing.Imaging.ImageFormat]::Png)
    $image.Dispose()
    return $w,$h
}
function Invoke-PanelClick([int]$x,[int]$y) {
    $point=$y*65536+$x
    [void][FloatWindow]::SendMessage($window,513,1,$point)
    [void][FloatWindow]::SendMessage($window,514,0,$point)
    Start-Sleep -Milliseconds 200
}
$before=Save-PanelImage 'real'
if ($before[1] -gt 110) {throw 'Start with the widget collapsed'}
Invoke-PanelClick 16 16
$open=Save-PanelImage 'real-open'
if($open[1] -le $before[1]) { throw 'Expand failed' }
$scale=$open[0]/362
if ($Refresh) {
    Invoke-PanelClick (270*$scale) (23*$scale)
    $null=Save-PanelImage 'refreshing'
    Start-Sleep -Seconds 10
    $null=Save-PanelImage 'refreshed'
}
Invoke-PanelClick (40*$scale) (160*$scale)
$detail=Save-PanelImage 'real-detail'
Invoke-PanelClick (338*$scale) (23*$scale)
$after=Save-PanelImage 'real-return'
if($after[1] -ne $before[1] -or $detail[1] -le $open[1]) { throw 'Details or collapse failed' }
} finally { [void][FloatWindow]::SetThreadDpiAwarenessContext($oldDpi) }
