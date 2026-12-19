<#
.SYNOPSIS
  Installs a portable Win32-OpenSSH server (password auth, SFTP starting in a chosen
  folder, LAN-only firewall rule) on Windows 10 / tiny10 / LTSC. Must run elevated.
  Idempotent: re-running only changes what differs.
#>
[CmdletBinding()]
param(
    [string]$SshUser = $env:USERNAME,
    [string]$SftpStartDir = (Join-Path $env:USERPROFILE 'Pictures\Screenshots'),
    [string]$OpenSshVersion = '10.4.0.0p1-Preview',
    [int]$Port = 22
)
$ErrorActionPreference = 'Stop'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Install-Sshd.ps1 must run elevated (Administrator).' }

$dst = 'C:\Program Files\OpenSSH'
$sshdExe = Join-Path $dst 'sshd.exe'

if (-not (Test-Path $sshdExe)) {
    $zip = Join-Path $env:TEMP 'OpenSSH-Win64.zip'
    $url = "https://github.com/PowerShell/Win32-OpenSSH/releases/download/$OpenSshVersion/OpenSSH-Win64.zip"
    Write-Host "Downloading $url"
    Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
    $tmp = Join-Path $env:TEMP ('openssh_unpack_' + [guid]::NewGuid().ToString('N'))
    Expand-Archive -Path $zip -DestinationPath $tmp -Force
    $found = Get-ChildItem -Path $tmp -Recurse -Filter 'sshd.exe' | Select-Object -First 1
    if (-not $found) { throw 'sshd.exe not found in the downloaded archive' }
    New-Item -ItemType Directory -Path $dst -Force | Out-Null
    Copy-Item -Path (Join-Path $found.DirectoryName '*') -Destination $dst -Recurse -Force
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item $zip -Force -ErrorAction SilentlyContinue
    Write-Host "Copied OpenSSH to $dst"
} else {
    Write-Host "OpenSSH already present in $dst"
}

if (-not (Get-Service sshd -ErrorAction SilentlyContinue)) {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dst 'install-sshd.ps1')
    if (-not (Get-Service sshd -ErrorAction SilentlyContinue)) { throw 'install-sshd.ps1 did not register the sshd service' }
    Write-Host 'sshd + ssh-agent services registered'
}

# --- sshd_config -------------------------------------------------------------
$cfgDir = Join-Path $env:ProgramData 'ssh'
$cfg = Join-Path $cfgDir 'sshd_config'
New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null
if (-not (Test-Path $cfg)) { Copy-Item (Join-Path $dst 'sshd_config_default') $cfg -Force }
$orig = Get-Content -Path $cfg -Raw
$t = $orig

# SFTP subsystem starts in the requested folder (shell/scp stay enabled)
$t = [regex]::Replace($t, '(?m)^Subsystem[ \t]+sftp[ \t]+sftp-server\.exe[^\r\n]*', ('Subsystem sftp sftp-server.exe -d "' + $SftpStartDir + '"'))
# password auth for the LAN
$t = [regex]::Replace($t, '(?m)^#PasswordAuthentication[ \t]+yes[^\r\n]*', 'PasswordAuthentication yes')
$t = [regex]::Replace($t, '(?m)^#PubkeyAuthentication[ \t]+yes[^\r\n]*', 'PubkeyAuthentication yes')
if ($t -notmatch '(?m)^PasswordAuthentication[ \t]') { $t += "`r`nPasswordAuthentication yes`r`n" }
if ($t -notmatch '(?m)^PermitEmptyPasswords[ \t]') { $t += "`r`nPermitEmptyPasswords no`r`n" }
if ($Port -ne 22) {
    if ($t -match '(?m)^#Port[ \t]+22') { $t = [regex]::Replace($t, '(?m)^#Port[ \t]+22[^\r\n]*', ('Port ' + $Port)) }
    elseif ($t -notmatch '(?m)^Port[ \t]') { $t += "`r`nPort $Port`r`n" }
}
if ($t -match '(?m)^AllowUsers[ \t]') {
    $t = [regex]::Replace($t, '(?m)^AllowUsers[^\r\n]*', ('AllowUsers ' + $SshUser))
} else {
    $t += "`r`nAllowUsers $SshUser`r`n"
}
$changed = ($t -ne $orig)
if ($changed) {
    Set-Content -Path $cfg -Value $t -Encoding Ascii -Force
    Write-Host 'sshd_config updated'
} else {
    Write-Host 'sshd_config already up to date'
}

if (-not (Test-Path $SftpStartDir)) { New-Item -ItemType Directory -Path $SftpStartDir -Force | Out-Null }

# --- firewall (LAN only: LocalSubnet works even when Wi-Fi is classed Public)
if (-not (Get-NetFirewallRule -Name 'sshd-LAN' -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -Name 'sshd-LAN' -DisplayName 'OpenSSH SSH/SFTP (sshd) - LocalSubnet only' -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort $Port -RemoteAddress LocalSubnet -Profile Any | Out-Null
    Write-Host 'firewall rule sshd-LAN created'
}

# --- service -----------------------------------------------------------------
Set-Service sshd -StartupType Automatic
$svc = Get-Service sshd
if ($svc.Status -ne 'Running') { Start-Service sshd }
elseif ($changed) { Restart-Service sshd }
Start-Sleep -Seconds 2
$svc = Get-Service sshd
Write-Host ("sshd: {0} (startup {1})" -f $svc.Status, $svc.StartType)
$listen = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue
if ($listen) { $listen | ForEach-Object { Write-Host ("listening: {0}:{1}" -f $_.LocalAddress, $_.LocalPort) } }
else { Write-Warning "sshd is not listening on port $Port" }
