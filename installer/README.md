# Nishro TFTP — Windows installer

This folder builds a single, signed-style `NishroTFTP-Setup-X.Y.Z.exe`
that installs Nishro TFTP on a stock Windows 10 / 11 / Server 2019+ box
the same way any commercial Windows app does:

- Per-machine install under `C:\Program Files\Nishro TFTP\`.
- Listed in **Settings → Apps → Installed apps** (Add/Remove Programs).
- Start Menu folder + optional Desktop shortcut.
- **Auto-installs Npcap** (kernel driver) silently if it isn't already
  present, with WinPcap API compatibility enabled.
- Adds a Windows Firewall **inbound rule** for the admin web UI on
  TCP 8011 so other machines on the LAN can reach the dashboard.
- Uninstaller preserves user data (config, credentials, logs, daily
  stats) by default; the operator gets a one-click "remove all data"
  option at uninstall time.

After install, the operator double-clicks the desktop shortcut (UAC
prompt → console window opens → browse to <http://127.0.0.1:8011>).
That's it for first-run; subsequent launches are the same.

## What you need before building

| Tool                     | Where to get it                                                                                  |
| ------------------------ | ------------------------------------------------------------------------------------------------ |
| **Inno Setup 6.x**       | <https://jrsoftware.org/isdl.php> — install with the Unicode build. ISCC.exe must end up on PATH or at `C:\Program Files (x86)\Inno Setup 6\ISCC.exe`. |
| **Npcap free installer** | <https://npcap.com/#download> — download the latest `npcap-X.YZ.exe` and drop it in this folder renamed to `npcap.exe`. |
| **PyInstaller bundle**   | Run `..\build_exe.bat` first; it produces `..\dist\nishro_tftp\` which the installer wraps.      |

## How to build

From the repo root (`v1\`):

```bat
build_installer.bat
```

That script chains:

1. `build_exe.bat` → fresh PyInstaller bundle in `dist\nishro_tftp\`.
2. `iscc installer\nishro_tftp.iss` → wraps the bundle + `npcap.exe`
   into `installer\Output\NishroTFTP-Setup-2.4.1.exe`.

The installer .exe is the only file the operator needs. Sign it with
your code-signing certificate before shipping if you have one — Windows
SmartScreen will warn about an unsigned setup.exe.

## Bumping the version

Two places need updating in lockstep when you cut a new release:

1. `installer\nishro_tftp.iss` — `#define MyAppVersion "X.Y.Z"`.
2. `CHANGELOG.md` — add a new entry at the top.

The PyInstaller bundle version isn't user-visible; matching it is
optional but keeps things tidy.

## Npcap licensing

The free edition of Npcap is what `npcap.exe` here points at. Its
license **permits redistribution for personal, educational, R&D, and
non-profit use**. Commercial redistribution as part of a product
shipped to external customers requires the **Npcap OEM** license
(paid). For Nishad Shahriair Roni's own lab + provisioning use this is fine; if
you ever ship Nishro TFTP to a third party with the bundled Npcap,
get the OEM SKU first or strip Npcap out and have the operator
install it manually (the installer's `IsNpcapInstalled` probe will
then just skip the Npcap install step).

Reference: <https://npcap.com/oem/redist.html>

## Customising

Common tweaks live near the top of `nishro_tftp.iss`:

| Tweak                            | Where                                                       |
| -------------------------------- | ----------------------------------------------------------- |
| Default install dir              | `DefaultDirName={autopf}\{#MyAppName}`                     |
| Web-UI firewall port             | The hard-coded `8011` in the `[Run]` netsh line             |
| Optional vs default desktop icon | The `Flags: checkedonce` on the `desktopicon` task          |
| Skip the Npcap install entirely  | Delete the `Source: "npcap.exe"` line and the `[Run]` line  |

## What the installer does NOT do

- **Install as a Windows service.** That's a separate decision per
  deployment (most internal lab boxes run it as a console app launched
  from a desktop shortcut). If you want service-mode, run
  `sc create NishroTFTP binPath= "..."` after install — see
  `docs\DEPLOY.md` for the recipe.
- **Touch Npcap on uninstall.** Other tools (Wireshark, nmap) depend on
  it; ripping it out from under them would be hostile. Operators can
  uninstall Npcap separately if they want.
- **Change the engine choice.** Engine (Python vs C) is decided in
  `config.yaml` after install via the Admin Config tab.
