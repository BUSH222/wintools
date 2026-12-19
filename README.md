# wintools

Custom tweaks and small self-built tools for a Windows 10 (tiny10 / LTSC) install, packaged as
idempotent setup scripts so the whole setup can be recreated from a fresh installation.

Not included: the `mactouch` Magic Trackpad driver/helper (it lives with its own project).

## What it sets up

| Piece | Runs as | Effect |
|---|---|---|
| **OpenSSH server** (`sshd`) | Windows service, Automatic (starts at boot) | SSH + SFTP into the machine: password auth, `AllowUsers <SshUser>`, LAN-only firewall rule. SFTP sessions start in `SftpStartDir` (`Subsystem sftp sftp-server.exe -d "<dir>"`); there is no `ForceCommand`, so normal `ssh` shell access and read/write work as well. |
| **mDNS responder** (`mdnsresponder.exe`) | HKCU `Run` value `MdnsResponder` | Answers mDNS `A` queries for `<MdnsName>` (default `imac-windows.local`) and `<computername>.local` with this host's current LAN IPv4, resolved per query, so `.local` names follow DHCP. Logs to `%LOCALAPPDATA%\mdnsresponder.log`. |
| **Screenshot helper** (`snaphotkey.exe`) | HKCU `Run` value `SnapHotkey` | `Win+Shift+3` (macOS Shift+Cmd+3 style) saves the whole virtual screen to `<Pictures>\Screenshots\Screenshot yyyy-MM-dd HHmmss.png` and copies it to the clipboard. `snapfullscreen.exe` is the same capture as a one-shot tool. |
| **Black wallpaper** | one-shot script | Sets the desktop to pure `#000000` (black PNG + HKCU wallpaper values + `SystemParametersInfo`). |

Where things end up: helpers built to `%USERPROFILE%\bin\`, OpenSSH unpacked to
`C:\Program Files\OpenSSH`, sshd config in `C:\ProgramData\ssh\sshd_config`, firewall rules
`sshd-LAN` (TCP 22) and `mdns-responder-LAN` (UDP 5353) both scoped to `LocalSubnet`
(Windows usually classifies home Wi-Fi as *Public*; the subnet scope keeps it LAN-only).

Task Manager's Startup tab only lists registry `Run` values and Startup-folder shortcuts, so it
shows `MdnsResponder` and `SnapHotkey`. `sshd` is a service (find it in `services.msc`); before
the helpers are installed the mDNS logic was a scheduled task on the original box, which is
also not in Task Manager.

## Repository layout

```
Setup.ps1                          main entry: self-elevates via UAC, runs the three steps
Uninstall.ps1                      removes services, firewall rules, Run values, helpers, OpenSSH
steps/Install-Sshd.ps1             portable Win32-OpenSSH + sshd_config + firewall + service
steps/Install-Helpers.ps1          builds helpers with csc.exe, Run values, firewall, starts them
steps/Set-BlackWallpaper.ps1       pure black wallpaper
tools/mdnsresponder/MdnsResponder.cs   mDNS A-record responder (takes names as argv)
tools/snaphotkey/SnapHotkey.cs         WH_KEYBOARD_LL hook for Win+Shift+3 + capture
tools/snaphotkey/snap.manifest         PerMonitorV2 DPI manifest used for all helpers
tools/snapfullscreen/SnapFullScreen.cs one-shot full-screen capture
```

## Requirements

- Windows 10 1809+ (tested on 19044 / tiny10 LTSC 2021)
- .NET Framework 4.x (`C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe` builds the helpers)
- Internet access to github.com (downloads the `OpenSSH-Win64.zip` release asset)
- An admin account: `Setup.ps1` re-launches itself elevated, so accept the UAC prompt.
  Run it from the account whose profile will own the SSH login / helpers (UAC keeps the same
  HKCU hive, so the Run values land in that user's registry).

## Usage

```powershell
git clone https://github.com/bush222/wintools.git
cd wintools
powershell -ExecutionPolicy Bypass -File .\Setup.ps1

# with options:
powershell -ExecutionPolicy Bypass -File .\Setup.ps1 -MdnsName myhost.local -SshUser admin -SftpStartDir C:\Users\admin\Pictures\Screenshots

# partial runs:
powershell -ExecutionPolicy Bypass -File .\Setup.ps1 -SkipSsh
```

Notes:

- `steps/Install-Sshd.ps1` is idempotent: existing `C:\Program Files\OpenSSH` is reused, the
  `sshd_config` edits are applied with regex and only rewrite/restart sshd when something changed.
- `steps/Install-Helpers.ps1` compiles the three C# sources with `csc.exe` (no binaries are
  committed) and (re)starts the two resident helpers.
- OpenSSH version is pinned to `10.4.0.0p1-Preview`; override with `-OpenSshVersion` (any
  `PowerShell/Win32-OpenSSH` release tag that ships `OpenSSH-Win64.zip`).

## Connecting from macOS (CloudMounter / Finder-less SFTP)

- SFTP: server `imac-windows.local` (or the IP), port 22, user `<SshUser>`, the Windows password.
  The session starts in `Pictures\Screenshots`; read/write works everywhere the account can write.
- Verify mDNS from the Mac: `dns-sd -G v4 imac-windows.local` or `ping imac-windows.local`.
- The SSH shell (optional) opens `cmd.exe`; set `HKLM\SOFTWARE\OpenSSH` value `DefaultShell`
  (REG_SZ, e.g. `C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe`) if you want PowerShell.
- `ssh-agent` is registered by OpenSSH's installer but left Manual (demand start).

## Uninstall

```powershell
powershell -ExecutionPolicy Bypass -File .\Uninstall.ps1
```

Removes the Run values, helpers, firewall rules, sshd/ssh-agent services and OpenSSH files. The
wallpaper is left as-is; delete the `HKCU\Control Panel\Desktop\Wallpaper` value and
`Pictures\wallpaper-black.png` if you want the default back.

## Limitations

- The mDNS responder binds its sockets once at start: after the host's Wi-Fi moves to another
  subnet, restart `mdnsresponder.exe` (the logon entry brings it back after a reboot).
- The screenshot hook runs at normal integrity; `Win+Shift+3` is not seen while an elevated
  ("Run as administrator") window has focus.
- Activation of Windows itself is not part of this repo.
