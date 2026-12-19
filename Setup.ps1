<#
.SYNOPSIS
  wintools setup - recreates the custom tools of a Windows 10 / tiny10 install:

   1. OpenSSH server (Win32-OpenSSH, password auth, LAN only, SFTP starts in
      <SftpStartDir>, full SSH shell + read/write as the admin user)
   2. mDNS responder  (<MdnsName> -> this host's LAN IP, resolved per query)
   3. Win+Shift+3 screenshot helper (full screen PNG -> Pictures\Screenshots + clipboard)
   4. Pure black (#000000) desktop wallpaper

  Run from a normal PowerShell; it re-launches itself elevated (one UAC prompt):
      powershell -ExecutionPolicy Bypass -File .\Setup.ps1
  Options:
      -MdnsName imac-windows.local  -SshUser admin  -SftpStartDir C:\Users\admin\Pictures\Screenshots
      -SkipSsh  -SkipHelpers  -SkipWallpaper
#>
[CmdletBinding()]
param(
    [string]$MdnsName = 'imac-windows.local',
    [string]$SshUser = $env:USERNAME,
    [string]$SftpStartDir = (Join-Path $env:USERPROFILE 'Pictures\Screenshots'),
    [string]$OpenSshVersion = '10.4.0.0p1-Preview',
    [switch]$SkipSsh,
    [switch]$SkipHelpers,
    [switch]$SkipWallpaper
)
$ErrorActionPreference = 'Stop'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host 'Elevating (accept the UAC prompt)...'
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'),
                 '-MdnsName', ('"' + $MdnsName + '"'),
                 '-SshUser', ('"' + $SshUser + '"'),
                 '-SftpStartDir', ('"' + $SftpStartDir + '"'),
                 '-OpenSshVersion', ('"' + $OpenSshVersion + '"'))
    if ($SkipSsh) { $argList += '-SkipSsh' }
    if ($SkipHelpers) { $argList += '-SkipHelpers' }
    if ($SkipWallpaper) { $argList += '-SkipWallpaper' }
    $p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -PassThru -ArgumentList $argList
    # wait on the elevated process handle only: Start-Process -Wait also waits for its
    # long-running helper children (mdnsresponder, snaphotkey) and would never return
    $p.WaitForExit()
    Write-Host ("elevated setup finished, exit code {0}; log: {1}" -f $p.ExitCode, (Join-Path $env:TEMP 'wintools-setup.log'))
    exit $p.ExitCode
}

$steps = Join-Path $PSScriptRoot 'steps'
$logPath = Join-Path $env:TEMP 'wintools-setup.log'
try { Start-Transcript -Path $logPath -Force | Out-Null } catch { }
if (-not $SkipSsh) {
    Write-Host '=== [1/3] OpenSSH server (sshd) ==='
    & (Join-Path $steps 'Install-Sshd.ps1') -SshUser $SshUser -SftpStartDir $SftpStartDir -OpenSshVersion $OpenSshVersion
}
if (-not $SkipHelpers) {
    Write-Host '=== [2/3] mDNS responder + screenshot helper ==='
    & (Join-Path $steps 'Install-Helpers.ps1') -MdnsName $MdnsName
}
if (-not $SkipWallpaper) {
    Write-Host '=== [3/3] Black wallpaper ==='
    & (Join-Path $steps 'Set-BlackWallpaper.ps1')
}

try { Stop-Transcript | Out-Null } catch { }
Write-Host ''
Write-Host 'wintools setup complete.'
if (-not $SkipSsh) {
    Write-Host ("  SFTP/SSH : sftp://{0}@{1}   (port 22, password auth, start dir {2})" -f $SshUser, $MdnsName, $SftpStartDir)
}
if (-not $SkipHelpers) {
    Write-Host ("  mDNS     : {0} -> this host's LAN IP  (restart mdnsresponder.exe after a subnet change)" -f $MdnsName)
    Write-Host '  screenshot: Win+Shift+3 saves a full-screen PNG to Pictures\Screenshots and the clipboard'
}
