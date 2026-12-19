<#
.SYNOPSIS
  Sets the desktop wallpaper to pure black (#000000) without needing the Settings app:
  writes a black PNG, sets the HKCU wallpaper values and calls SystemParametersInfo.
#>
[CmdletBinding()]
param(
    [string]$Path = (Join-Path $env:USERPROFILE 'Pictures\wallpaper-black.png')
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$dir = Split-Path -Parent $Path
if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
$bmp = New-Object System.Drawing.Bitmap 1920, 1080
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.Clear([System.Drawing.Color]::FromArgb(0, 0, 0))
$g.Dispose()
$bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
$bmp.Dispose()

Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name 'WallpaperStyle' -Value '10'
Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name 'TileWallpaper' -Value '0'
Set-ItemProperty -Path 'HKCU:\Control Panel\Colors' -Name 'Background' -Value '0 0 0'

if (-not ('W32.SPI' -as [type])) {
    Add-Type @"
using System;
using System.Runtime.InteropServices;
namespace W32 {
  public class SPI {
    [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    public static extern bool SystemParametersInfo(int uiAction, int uiParam, string pvParam, int fWinIni);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    public static extern bool SystemParametersInfo(int uiAction, int uiParam, System.Text.StringBuilder pvParam, int fWinIni);
  }
}
"@
}
$ok = [W32.SPI]::SystemParametersInfo(0x0014, 0, $Path, 0x0003)   # SPI_SETDESKWALLPAPER, UPDATEINIFILE|SENDWININICHANGE
$sb = New-Object System.Text.StringBuilder 260
[void][W32.SPI]::SystemParametersInfo(0x0073, 260, $sb, 0)        # SPI_GETDESKWALLPAPER
Write-Host ("wallpaper set: {0}; active wallpaper: {1}" -f $ok, $sb.ToString())
