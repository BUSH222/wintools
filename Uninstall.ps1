<#
.SYNOPSIS
  Reverts what Setup.ps1 installed: helpers + Run values + firewall rules, sshd service
  and OpenSSH files. Leaves the wallpaper and your own Pictures folder alone.
  Run from a normal PowerShell; re-launches itself elevated.
#>
[CmdletBinding()]
param(
    [string]$BinDir = (Join-Path $env:USERPROFILE 'bin')
)
$ErrorActionPreference = 'Continue'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -PassThru -Wait -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"' + $PSCommandPath + '"'),'-BinDir',('"' + $BinDir + '"'))
    exit $p.ExitCode
}

foreach ($n in @('mdnsresponder', 'snaphotkey')) {
    Get-Process $n -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
Remove-ItemProperty -Path $run -Name 'MdnsResponder' -ErrorAction SilentlyContinue
Remove-ItemProperty -Path $run -Name 'SnapHotkey' -ErrorAction SilentlyContinue
foreach ($f in @('mdnsresponder.exe', 'snaphotkey.exe', 'snapfullscreen.exe')) {
    Remove-Item (Join-Path $BinDir $f) -Force -ErrorAction SilentlyContinue
}

Remove-NetFirewallRule -Name 'mdns-responder-LAN' -ErrorAction SilentlyContinue
Remove-NetFirewallRule -Name 'sshd-LAN' -ErrorAction SilentlyContinue

if (Get-Service sshd -ErrorAction SilentlyContinue) {
    Stop-Service sshd -Force -ErrorAction SilentlyContinue
    sc.exe delete sshd | Out-Null
}
if (Get-Service ssh-agent -ErrorAction SilentlyContinue) {
    sc.exe delete ssh-agent | Out-Null
}
Start-Sleep -Seconds 1
Remove-Item 'C:\Program Files\OpenSSH' -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $env:ProgramData 'ssh') -Recurse -Force -ErrorAction SilentlyContinue

Write-Host 'wintools uninstall complete (wallpaper left as-is; remove HKCU wallpaper values / wallpaper-black.png manually if wanted).'
