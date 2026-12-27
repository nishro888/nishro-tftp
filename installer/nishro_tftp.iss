; ============================================================================
;  Nishro TFTP - Windows installer (Inno Setup 6.x)
; ----------------------------------------------------------------------------
;  Wraps the PyInstaller one-folder build at ..\dist\nishro_tftp\ plus a
;  bundled Npcap installer into a single setup.exe. The result behaves like
;  a normal Windows application:
;
;    * Installs to C:\Program Files\Nishro TFTP\ (per-machine)
;    * Auto-installs Npcap (kernel driver, required for raw L2 sockets)
;      with WinPcap API compatibility enabled, but only if Npcap is missing
;    * Adds Start Menu + (optional) Desktop shortcuts
;    * Adds a Windows Firewall rule for the admin web UI port (8011/tcp)
;    * Listed in Add/Remove Programs (uninstaller registered with Windows)
;    * Uninstall preserves user data (config, credentials, logs, daily stats)
;      unless the operator explicitly opts in to a full wipe at the prompt
;
;  Build prerequisite: run ..\build_exe.bat first to produce the bundle.
;  Then place the latest free Npcap installer at .\npcap.exe and run
;  ..\build_installer.bat (or invoke iscc directly).
;
;  Inno Setup 6.0+ is required (Unicode build).
; ============================================================================

#define MyAppName        "Nishro TFTP"
#define MyAppVersion     "2.4.1"
#define MyAppPublisher   "BDCOM Dhaka R&D Center"
#define MyAppExeName     "nishro_tftp.exe"
; If/when this lands on a public git host, set MyAppURL and re-enable the
; AppPublisherURL / AppSupportURL / AppUpdatesURL lines below. A dead link
; in Add/Remove Programs looks worse than no link, so we omit them today.
; Stable upgrade-tracking GUID. DO NOT change between releases or upgrades
; will install side-by-side instead of replacing. The doubled outer braces
; are Inno Setup's escape for a literal ``{`` -- this expands to the
; string ``{B3D3F8F4-4F2A-4F3C-9C2A-1ED0F4501234}`` at compile time.
#define MyAppId          "{{B3D3F8F4-4F2A-4F3C-9C2A-1ED0F4501234}}"

[Setup]
AppId={#MyAppId}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
;AppPublisherURL={#MyAppURL}
;AppSupportURL={#MyAppURL}
;AppUpdatesURL={#MyAppURL}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
DisableDirPage=auto
OutputDir=Output
OutputBaseFilename=NishroTFTP-Setup-{#MyAppVersion}
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
; Inno Setup 6.3+ recommends ``x64compatible`` (matches x64 + arm64 hosts).
; If you must compile under 6.0-6.2, fall back to ``x64`` (deprecated alias).
ArchitecturesInstallIn64BitMode=x64compatible
ArchitecturesAllowed=x64compatible
; Per-machine install (writes to Program Files + HKLM uninstall key).
PrivilegesRequired=admin
PrivilegesRequiredOverridesAllowed=
; Reuse the favicon as the setup + uninstaller icon.
SetupIconFile=..\web\static\img\favicon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
UninstallDisplayName={#MyAppName} {#MyAppVersion}
; Stop the user's existing instance during upgrade so the .exe isn't held open.
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a &desktop shortcut"; GroupDescription: "Additional shortcuts:"; Flags: checkedonce
Name: "firewallrule"; Description: "Add a Windows Firewall rule for the admin web UI (TCP 8011, all profiles)"; GroupDescription: "Network:"; Flags: checkedonce

[Files]
; PyInstaller one-file build: a single self-contained nishro_tftp.exe that
; extracts its runtime to %TEMP% on each launch. Slightly slower cold start
; than one-folder mode but trivial to install and update (one file). The
; spec at ..\nishro_tftp.spec is the source of truth -- if you switch to
; one-folder mode (EXE + COLLECT), change this to
; ``..\dist\nishro_tftp\*`` with ``Flags: ignoreversion recursesubdirs``.
Source: "..\dist\nishro_tftp.exe"; DestDir: "{app}"; Flags: ignoreversion

; Bundled free-edition Npcap installer. Drop the latest npcap-X.YZ.exe
; from https://npcap.com/ in this directory and rename it to npcap.exe.
; The build script will refuse to compile if it's missing.
Source: "npcap.exe"; DestDir: "{tmp}"; Flags: deleteafterinstall; Check: NeedNpcapInstall

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; Comment: "Start the Nishro TFTP server (requires elevation)"
; Folder shortcut so the operator can browse to config.yaml / logs / tftp_root
; without having to remember the install path. ``Filename`` pointed at the
; install dir opens File Explorer there.
Name: "{group}\{#MyAppName} install folder"; Filename: "{app}"; Comment: "Open the Nishro TFTP install folder"
Name: "{group}\Uninstall {#MyAppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
; Step 1: install Npcap silently, only if it isn't already installed.
; /S                = silent install
; /winpcap_mode=yes = enable WinPcap API compatibility (REQUIRED -- scapy and
;                     our send/recv path both rely on this layer)
; /loopback_support=yes = capture loopback traffic too (cheap; useful for
;                         debugging on the same host)
Filename: "{tmp}\npcap.exe"; \
    Parameters: "/S /winpcap_mode=yes /loopback_support=yes"; \
    StatusMsg: "Installing Npcap kernel driver (required for raw L2 sockets)..."; \
    Check: NeedNpcapInstall; \
    Flags: waituntilterminated

; Step 2: open the firewall for the admin web UI on TCP 8011 (default port).
; Quietly succeed if the rule already exists (older install).
Filename: "netsh.exe"; \
    Parameters: "advfirewall firewall add rule name=""Nishro TFTP Web UI"" dir=in action=allow protocol=TCP localport=8011 program=""{app}\{#MyAppExeName}"""; \
    StatusMsg: "Adding Windows Firewall rule for the admin web UI..."; \
    Tasks: firewallrule; \
    Flags: runhidden waituntilterminated

; Step 3: optional one-click launch from the finish page. The exe's manifest
; requests UAC; the installer is already elevated so it inherits cleanly.
Filename: "{app}\{#MyAppExeName}"; \
    Description: "Launch {#MyAppName} now"; \
    Flags: postinstall nowait skipifsilent

[UninstallRun]
; Mirror of the firewall rule add. ``runhidden`` keeps the console out of
; the user's face; ``skipifdoesntexist`` is implicit -- netsh exits 1 when
; the rule is missing, which Inno tolerates. ``RunOnceId`` ensures Inno
; only runs this once even if the uninstaller is invoked multiple times.
Filename: "netsh.exe"; \
    Parameters: "advfirewall firewall delete rule name=""Nishro TFTP Web UI"""; \
    Flags: runhidden waituntilterminated; \
    RunOnceId: "DelFirewallRule"

[Code]

(* Heuristic: Npcap >= 1.x writes its install state to one of these registry
   keys. We probe both the WOW6432Node (32-bit installer view) and the native
   path so it works whether the previously-installed Npcap was 32-bit or 64-
   bit shimmed. If either exists we assume Npcap is present and skip the
   bundled install. The user can always uninstall + re-run setup to upgrade. *)
function IsNpcapInstalled(): Boolean;
begin
  Result := RegKeyExists(HKLM, 'SOFTWARE\WOW6432Node\Npcap')
         or RegKeyExists(HKLM, 'SOFTWARE\Npcap')
         or DirExists(ExpandConstant('{sys}\Npcap'));
end;

function NeedNpcapInstall(): Boolean;
begin
  Result := not IsNpcapInstalled();
end;

(* Pre-install sanity check: refuse to install on Windows < 10.
   Raw L2 + Npcap both still work on 7/8.1 but the project only targets
   modern Windows so we draw the line clearly here. *)
function InitializeSetup(): Boolean;
var
  Version: TWindowsVersion;
begin
  GetWindowsVersionEx(Version);
  if Version.Major < 10 then begin
    MsgBox('Nishro TFTP requires Windows 10 or later.', mbError, MB_OK);
    Result := False;
  end else begin
    Result := True;
  end;
end;

(* Uninstall flow:
     1. After the registered files are removed, ask the operator whether to
        wipe the runtime data folder (config.yaml, auth.json, users.json,
        daily_sessions.json, logs\, tftp_root\, tftp_uploads\). Default is
        NO -- preserves data so a reinstall picks up where they left off.
     2. The %ProgramData%\Nishro TFTP\install.json seed marker is *always*
        removed when full data wipe is selected. (Leaving the marker after
        a wipe would put a fresh reinstall straight into LOCKOUT mode.)

   We do NOT touch Npcap on uninstall. Other Wireshark-like tools depend on
   it; ripping it out from under them would be hostile. The operator can
   uninstall Npcap separately from Add/Remove Programs if they want. *)
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Mres: Integer;
  ProgramDataDir: String;
begin
  if CurUninstallStep = usPostUninstall then
  begin
    Mres := MsgBox(
      'Remove Nishro TFTP runtime data too?' #13 #10 #13 #10 +
      '  - config.yaml (NIC, virtual IP, ACL, options)' #13 #10 +
      '  - auth.json (admin password hash)' #13 #10 +
      '  - users.json (employee-ID roster)' #13 #10 +
      '  - daily_sessions.json (per-day stats)' #13 #10 +
      '  - logs\, tftp_root\, tftp_uploads\' #13 #10 +
      '  - the install seed marker in %ProgramData%' #13 #10 #13 #10 +
      'YES = full removal (a future reinstall starts fresh)' #13 #10 +
      'NO  = keep data (a future reinstall picks up where you left off)',
      mbConfirmation, MB_YESNO or MB_DEFBUTTON2);
    if Mres = IDYES then
    begin
      DelTree(ExpandConstant('{app}'), True, True, True);
      ProgramDataDir := ExpandConstant('{commonappdata}\Nishro TFTP');
      if DirExists(ProgramDataDir) then
        DelTree(ProgramDataDir, True, True, True);
    end;
  end;
end;
