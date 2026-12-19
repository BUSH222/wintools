<#
.SYNOPSIS
  Builds and installs the two user-level helpers:
   - mdnsresponder.exe : answers mDNS A queries for <MdnsName> (+ <computername>.local)
   - snaphotkey.exe    : Win+Shift+3 full-screen screenshot -> Pictures\Screenshots + clipboard
   - snapfullscreen.exe: same capture as a one-shot tool
  Writes HKCU Run values and (if elevated) the UDP 5353 LAN firewall rule.
#>
[CmdletBinding()]
param(
    [string]$MdnsName = 'imac-windows.local',
    [string]$BinDir = (Join-Path $env:USERPROFILE 'bin')
)
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$tools = Join-Path $repoRoot 'tools'
$manifest = Join-Path $tools 'snaphotkey\snap.manifest'
$csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { throw "csc.exe (.NET Framework 4.x) not found at $csc" }
New-Item -ItemType Directory -Path $BinDir -Force | Out-Null

# stop running helpers first: the old exe files are locked and csc cannot overwrite them
foreach ($n in @('mdnsresponder', 'snaphotkey')) {
    Get-Process $n -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}
Start-Sleep -Milliseconds 400

function Build-Exe([string]$src, [string]$out, [string[]]$refs) {
    $a = @('/nologo', '/target:winexe', '/optimize+', ('/out:' + $out), ('/win32manifest:' + $manifest))
    if ($refs) { $a += $refs }
    $a += $src
    & $csc @a
    if ($LASTEXITCODE -ne 0) { throw "csc failed building $out" }
    Write-Host ("built " + $out)
}

$wfRefs = @('/r:System.Drawing.dll', '/r:System.Windows.Forms.dll')
Build-Exe (Join-Path $tools 'snaphotkey\SnapHotkey.cs')        (Join-Path $BinDir 'snaphotkey.exe')    $wfRefs
Build-Exe (Join-Path $tools 'snapfullscreen\SnapFullScreen.cs') (Join-Path $BinDir 'snapfullscreen.exe') $wfRefs
Build-Exe (Join-Path $tools 'mdnsresponder\MdnsResponder.cs')   (Join-Path $BinDir 'mdnsresponder.exe')  $null

# --- autostart (HKCU Run; same hive as the logged-on user when run via UAC from that user)
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
Set-ItemProperty -Path $run -Name 'MdnsResponder' -Value ('"' + (Join-Path $BinDir 'mdnsresponder.exe') + '" "' + $MdnsName + '"')
Set-ItemProperty -Path $run -Name 'SnapHotkey' -Value ('"' + (Join-Path $BinDir 'snaphotkey.exe') + '"')

# --- (re)start them now
Start-Process -FilePath (Join-Path $BinDir 'mdnsresponder.exe') -ArgumentList ('"' + $MdnsName + '"')
Start-Process -FilePath (Join-Path $BinDir 'snaphotkey.exe')
Start-Sleep -Milliseconds 800

# --- firewall for the responder (needs elevation)
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if ($isAdmin) {
    if (-not (Get-NetFirewallRule -Name 'mdns-responder-LAN' -ErrorAction SilentlyContinue)) {
        New-NetFirewallRule -Name 'mdns-responder-LAN' -DisplayName 'mDNS responder (UDP 5353) - LocalSubnet only' -Enabled True -Direction Inbound -Protocol UDP -Action Allow -LocalPort 5353 -RemoteAddress LocalSubnet -Profile Any | Out-Null
        Write-Host 'firewall rule mdns-responder-LAN created'
    }
} else {
    Write-Warning 'not elevated: skipped the UDP 5353 firewall rule (mdns queries from other hosts will be blocked)'
}

Write-Host ("mdnsresponder running: {0}; snaphotkey running: {1}" -f [bool](Get-Process mdnsresponder -ErrorAction SilentlyContinue), [bool](Get-Process snaphotkey -ErrorAction SilentlyContinue))
Write-Host "mDNS name: $MdnsName (log: $env:LOCALAPPDATA\mdnsresponder.log)"
